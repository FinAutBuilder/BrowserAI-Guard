<#
.SYNOPSIS
  BrowserAI Guard: check for and block Chrome's background on-device AI model downloads.

.DESCRIPTION
  Websites, including ad scripts, can make Google Chrome download its on-device AI model
  (several GB) in the background through Windows BITS, without a prompt. This script:

    Check (default)  Changes nothing. Shows large browser downloads in BITS, which Chrome AI
                     features were last used, the model's size on disk, and the guard settings.
    Fix              (Admin) Sets 10 Chrome policies, saves what was there before, and cancels
                     large Chrome component downloads in BITS.
    Undo             (Admin) Restores the policy values saved by Fix.

  Tested on Chrome 159 on Windows 11. Microsoft Edge is NOT covered (untested).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1
  powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1 -Mode Fix
  powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1 -Mode Fix -RemoveModel
  powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1 -Mode Undo
#>
[CmdletBinding()]
param(
    [ValidateSet('Check', 'Fix', 'Undo')]
    [string]$Mode = 'Check',
    # With Fix: also delete an already downloaded model (Chrome must be closed).
    [switch]$RemoveModel
)

$ErrorActionPreference = 'Stop'
$Version     = '1.0.0'
$PolicyKey   = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
$BackupDir   = Join-Path $env:ProgramData 'BrowserAI-Guard'
$BackupFile  = Join-Path $BackupDir 'backup.json'
$UserData    = Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'
$ModelDir    = Join-Path $UserData 'OptGuideOnDeviceModel'
$BigDownload = 500MB   # BITS jobs larger than this are treated as model downloads

# Only policies confirmed as "OK" in chrome://policy on Chrome 159 (Windows, unmanaged PC).
$Policies = [ordered]@{
    GenAILocalFoundationalModelSettings = @{ Value = 1; What = 'Never download the on-device AI model (Gemini Nano)' }
    BuiltInAIAPIsEnabled                = @{ Value = 0; What = 'Websites cannot use the built-in AI APIs (Summarizer, Prompt, Writer...)' }
    GeminiSettings                      = @{ Value = 1; What = 'Gemini in Chrome off' }
    AIModeSettings                      = @{ Value = 1; What = 'AI Mode in the address bar off' }
    HelpMeWriteSettings                 = @{ Value = 2; What = '"Help me write" off' }
    TabCompareSettings                  = @{ Value = 2; What = 'AI tab compare off' }
    CreateThemesSettings                = @{ Value = 2; What = 'AI-generated themes off' }
    DevToolsGenAiSettings               = @{ Value = 2; What = 'AI features in DevTools off' }
    HistorySearchSettings               = @{ Value = 2; What = 'AI history search off' }
    SearchContentSharingSettings        = @{ Value = 1; What = 'Page content is not shared with Google search/Lens' }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-PolicyValue([string]$Name) {
    $item = Get-ItemProperty -Path $PolicyKey -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    return $item.$Name
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    return '{0:N0} MB' -f ($Bytes / 1MB)
}

function Get-BigBitsJobs {
    $jobs = $null
    if (Test-Admin) { try { $jobs = Get-BitsTransfer -AllUsers -ErrorAction Stop } catch { $jobs = $null } }
    if ($null -eq $jobs) { $jobs = Get-BitsTransfer -ErrorAction SilentlyContinue }
    # BytesTotal is UInt64.MaxValue while the size is still unknown.
    @($jobs | Where-Object { $_.BytesTotal -gt $BigDownload -and $_.BytesTotal -ne [UInt64]::MaxValue })
}

function Show-Check {
    Write-Host "BrowserAI Guard $Version - Check (changes nothing)" -ForegroundColor Cyan

    Write-Host "`n[1] Large background downloads (BITS)" -ForegroundColor Yellow
    if (-not (Test-Admin)) { Write-Host '    (not admin: only your own jobs are visible)' }
    $big = Get-BigBitsJobs
    if ($big.Count -eq 0) { Write-Host '    None found.' -ForegroundColor Green }
    foreach ($j in $big) {
        Write-Host ('    {0} - {1}, {2} of {3}' -f $j.DisplayName, $j.JobState,
            (Format-Size $j.BytesTransferred), (Format-Size $j.BytesTotal)) -ForegroundColor Red
    }

    Write-Host "`n[2] Chrome AI use recorded by Chrome" -ForegroundColor Yellow
    $stateFile = Join-Path $UserData 'Local State'
    if (-not (Test-Path $stateFile)) {
        Write-Host '    Chrome profile not found.'
    } else {
        try {
            $og = (Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json).optimization_guide
            $usage = $og.model_execution.last_usage_by_feature
            $names = @()
            if ($usage) { $names = @($usage.PSObject.Properties) }
            if ($names.Count -eq 0) { Write-Host '    No AI feature use recorded.' -ForegroundColor Green }
            foreach ($p in $names) {
                # Chrome stores microseconds since 1601-01-01 (UTC).
                $when = [DateTime]::FromFileTimeUtc([Int64]$p.Value * 10).ToLocalTime()
                Write-Host ('    {0}: last used {1:yyyy-MM-dd HH:mm:ss}' -f $p.Name, $when)
            }
            if ($og.on_device) {
                Write-Host ('    Chrome hardware rating: performance_class {0}, VRAM {1} MB' -f
                    $og.on_device.performance_class, $og.on_device.vram_mb)
            }
            Write-Host '    Tip: compare these times with your browser history to find the site.'
        } catch {
            Write-Host "    Could not read Chrome's Local State: $($_.Exception.Message)"
        }
    }

    Write-Host "`n[3] Model on disk" -ForegroundColor Yellow
    if (Test-Path $ModelDir) {
        $size = (Get-ChildItem $ModelDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        if ($size -gt 0) { Write-Host "    $ModelDir : $(Format-Size $size)" -ForegroundColor Red }
        else { Write-Host '    Model folder exists but is empty.' -ForegroundColor Green }
    } else { Write-Host '    Not downloaded.' -ForegroundColor Green }

    Write-Host "`n[4] Guard settings (Chrome policies)" -ForegroundColor Yellow
    $set = 0
    foreach ($name in $Policies.Keys) {
        $now = Get-PolicyValue $name
        $want = $Policies[$name].Value
        if ($null -ne $now -and [int]$now -eq $want) { $set++; $mark = 'OK '; $color = 'Green' }
        elseif ($null -eq $now) { $mark = '-- '; $color = 'Gray' }
        else { $mark = '!! '; $color = 'Red' }
        Write-Host ('    {0}{1,-37} {2}' -f $mark, $name, $Policies[$name].What) -ForegroundColor $color
    }
    Write-Host "    $set of $($Policies.Count) set."
    if ($set -lt $Policies.Count) { Write-Host '    Run with -Mode Fix (as admin) to set them.' }
}

function Invoke-Fix {
    if (-not (Test-Admin)) { throw 'Fix needs an admin PowerShell (right-click > Run as administrator).' }
    Write-Host "BrowserAI Guard $Version - Fix" -ForegroundColor Cyan

    # Save the state before the first Fix only, so Undo returns to the original settings.
    if (-not (Test-Path $BackupFile)) {
        $backup = [ordered]@{}
        foreach ($name in $Policies.Keys) { $backup[$name] = Get-PolicyValue $name }
        New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
        $backup | ConvertTo-Json | Set-Content -Path $BackupFile -Encoding UTF8
        Write-Host "Saved previous values to $BackupFile"
    } else {
        Write-Host "Keeping the existing backup at $BackupFile"
    }

    New-Item -Path $PolicyKey -Force | Out-Null
    foreach ($name in $Policies.Keys) {
        Set-ItemProperty -Path $PolicyKey -Name $name -Value $Policies[$name].Value -Type DWord
        Write-Host ('  set {0,-37} = {1}' -f $name, $Policies[$name].Value)
    }

    foreach ($j in Get-BigBitsJobs) {
        if ($j.DisplayName -like '*Chrome*Component*') {
            Remove-BitsTransfer -BitsJob $j
            Write-Host "  cancelled BITS job: $($j.DisplayName) ($(Format-Size $j.BytesTotal))" -ForegroundColor Yellow
        } else {
            Write-Host "  left alone (not Chrome): $($j.DisplayName)"
        }
    }

    if ($RemoveModel -and (Test-Path $ModelDir)) {
        if (Get-Process chrome -ErrorAction SilentlyContinue) {
            Write-Host '  Model not removed: close Chrome completely (also the tray icon) and run again.' -ForegroundColor Yellow
        } else {
            Remove-Item -LiteralPath $ModelDir -Recurse -Force -Confirm
            Write-Host "  removed $ModelDir"
        }
    }

    Write-Host "`nDone. Restart Chrome, then check chrome://policy (all 10 should show OK)."
    Write-Host 'Chrome will now show "Managed by your organization". That is expected; see README.'
}

function Invoke-Undo {
    if (-not (Test-Admin)) { throw 'Undo needs an admin PowerShell.' }
    if (-not (Test-Path $BackupFile)) { throw "No backup found at $BackupFile. Nothing to undo." }
    Write-Host "BrowserAI Guard $Version - Undo" -ForegroundColor Cyan
    $backup = Get-Content $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($name in $Policies.Keys) {
        $old = $backup.$name
        if ($null -eq $old) {
            Remove-ItemProperty -Path $PolicyKey -Name $name -ErrorAction SilentlyContinue
            Write-Host "  removed $name"
        } else {
            Set-ItemProperty -Path $PolicyKey -Name $name -Value ([int]$old) -Type DWord
            Write-Host "  restored $name = $old"
        }
    }
    Remove-Item -LiteralPath $BackupFile -Force
    Write-Host "`nDone. Restart Chrome. Your previous policy values are back."
}

switch ($Mode) {
    'Check' { Show-Check }
    'Fix'   { Invoke-Fix }
    'Undo'  { Invoke-Undo }
}
