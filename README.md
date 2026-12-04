# BrowserAI Guard

**Stop websites from making Chrome download a multi-GB AI model in the background.**

Google Chrome can download its on-device AI model (Gemini Nano, about 3.5–4.3 GB) when a website asks for it through Chrome's built-in AI APIs, such as the Summarizer. Chrome needs only one click on the page. There's no prompt, no size warning and nothing in the downloads list. The download runs through Windows **BITS**, so in Task Manager it shows up as **"Service Host: Background Intelligent Transfer Service"**, not as Chrome.

The author found this through high in-game ping. Ad code on a website was the likely trigger: the ad-auction library Prebid.js has a `chromeAi` module that can start this download to turn page text into ad keywords.

## Is this you?

- Your ping or connection suddenly gets bad while Chrome is open, even in the background
- Task Manager shows **Background Intelligent Transfer Service** using lots of bandwidth
- `Get-BitsTransfer` in PowerShell shows **"Chrome Component Updater"** with a size of several GB

## Usage

Download `BrowserAI-Guard.ps1` and read it first. It's short, and you should always read scripts before running them.

```powershell
# 1. Check: changes nothing, no admin needed
powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1

# 2. Fix: run in an ADMIN PowerShell
powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1 -Mode Fix

#    Also delete a model that's already downloaded (close Chrome first)
powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1 -Mode Fix -RemoveModel

# 3. Undo: ADMIN, restores exactly what was there before Fix
powershell -ExecutionPolicy Bypass -File .\BrowserAI-Guard.ps1 -Mode Undo
```

After Fix or Undo, restart Chrome and open `chrome://policy` to see the result.

## What Fix does

It sets these Chrome policies under `HKLM\SOFTWARE\Policies\Google\Chrome`:

| Policy | Value | Effect |
|---|---|---|
| `GenAILocalFoundationalModelSettings` | 1 | **Never download the on-device model** |
| `BuiltInAIAPIsEnabled` | 0 | **Websites can't use Chrome's built-in AI** |
| `GeminiSettings` | 1 | Gemini in Chrome off |
| `AIModeSettings` | 1 | AI Mode in the address bar off |
| `HelpMeWriteSettings` | 2 | "Help me write" off |
| `TabCompareSettings` | 2 | AI tab compare off |
| `CreateThemesSettings` | 2 | AI-generated themes off |
| `DevToolsGenAiSettings` | 2 | AI in DevTools off |
| `HistorySearchSettings` | 2 | AI history search off |
| `SearchContentSharingSettings` | 1 | Page content isn't shared with Google search or Lens |

It also cancels **Chrome component downloads over 500 MB** in BITS. Other BITS jobs, like Windows Update, are left alone. Before changing anything, it saves the previous values to `C:\ProgramData\BrowserAI-Guard\backup.json` so Undo can restore them.

The first two policies stop the problem. The other eight turn off Chrome's other AI features. If you want those, remove the lines you don't want from the `$Policies` list in the script before running Fix.

## Important: "Managed by your organization"

After Fix, Chrome shows **"Your browser is managed by your organization"** in its menu and settings. **This is normal and not a hack.** Chrome shows it whenever policies are set on the PC, which is how this script works. Undo removes it, unless other policies were already set.

## What's tested, and what isn't

| | Status |
|---|---|
| All 10 policies show **OK** in `chrome://policy` | Tested on Chrome 159, Windows 11 Pro, unmanaged home PC |
| Check mode | Tested |
| Fix → Undo → Check | Tested on a PC where the policies were already set: Fix backed them up, Undo restored them, Check showed 10 of 10 |
| Undo on a PC **without** earlier policies (removes the values) | Not tested yet |
| Cancelling a running model download | Not tested yet (no download was running) |
| **Microsoft Edge** | **Not covered.** Edge has similar features, but nothing here was tested with Edge |
| Other Chrome channels (Beta, Dev, Canary) and other Chromium browsers | Not covered |
| Policies left out on purpose | `GenAiDefaultSettings` (cloud-managed only), `LensOverlaySettings` (replaced by `SearchContentSharingSettings`), `TabOrganizerSettings` (unknown in Chrome 159), `AutofillPredictionSettings` (deprecated) |

Check mode's "AI use recorded by Chrome" reads `optimization_guide.model_execution.last_usage_by_feature` from Chrome's `Local State` file. It shows **when** a feature was used, not **which site** used it. Compare the time with your browser history to find the site, but remember that matching times only show a correlation, not proof.

## Reports

- Prebid.js: [prebid/Prebid.js#16395](https://github.com/prebid/Prebid.js/issues/16395). An opt-out, `allowModelDownload: false`, is proposed in [#16404](https://github.com/prebid/Prebid.js/pull/16404). Websites have to choose to use it.
- Chromium: [issue 592152491](https://issues.chromium.org/issues/592152491), asking Chrome not to let sites start multi-GB downloads without a prompt.

## License

MIT. See [LICENSE](LICENSE). No warranty: you run this at your own risk, and you can undo it with `-Mode Undo`.
