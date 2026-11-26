# Extensions profiles tabs and native browser UI

## What features do current Chrome style and Alloy style actually expose?

### Takeaway
Modern CEF is substantially more than a page renderer: both styles use Chrome bootstrap, and Chrome style exposes a Chrome browser window, including Chrome UI and browser services. Alloy style is for more heavily custom UI and has different feature and integration constraints; comparing stock Chromium against CEF without naming style and release is misleading.

### Cited Findings
- CEF documents that Alloy bootstrap was removed in M128 and that both Chrome and Alloy styles use the Chrome bootstrap; Chrome-style browser is based on Chrome Browser objects and includes advanced Chrome-layer features such as autofill, extensions and device and permission dialogs. [CEF architecture](https://github.com/chromiumembedded/cef/blob/master/docs/architecture.md)
- CEF's tutorial describes Chrome style as full Chrome UI with tabs and address bar and Alloy as an application-controlled UI; stock cefsimple supports both. [CEF hands-on tutorial](https://github.com/chromiumembedded/cef/blob/master/docs/hands_on_tutorial.md)
- Architecture documentation says Chrome style requires Views, but more recent master CEF headers explicitly document Chrome-style native-hosted non-Views popup handling under `CEF_API_ADDED(14600)`. Treat the older document's categorical claim as stale and verify Linux platform behavior for a pinned release. [CEF architecture](https://github.com/chromiumembedded/cef/blob/master/docs/architecture.md), [CEF current types header](https://github.com/chromiumembedded/cef/blob/master/include/internal/cef_types.h)
- Chromium's application layer maintains browser-scoped features including omnibox, bookmarks bar, side panels and a vertical-tab state controller, using Profile, session and browser-window objects. CEF client API access to these specific internal objects is a separate question. [Chromium browser design](https://github.com/chromium/chromium/blob/main/docs/chrome_browser_design_principles.md)
- CEF's API offers multiple request contexts with independent or shared storage; contexts with an empty cache path use an in-memory incognito cache. [CEF request context header](https://github.com/chromiumembedded/cef/blob/master/include/cef_request_context.h)

### Inferences
- A CEF Chrome-style window may preserve more browser features than an Alloy-style embedded page, but using the full stock UI does not itself establish an API for replacing tab strip and omnibox with a Zig/zlay shell while keeping Chromium's tab semantics.
- Separate CEF request contexts show isolation and in-memory support; they do not alone prove full Chrome profile picker, switching, key storage, session UI or behavior parity.

### Gaps
- No source establishes a complete parity matrix for CEF Linux Chrome style versus Chromium in version 160, or a stock public API enabling the exact zlay/SDL layout and native Chrome tab strip replacement. Proof requires a pinned-binary prototype.

## What are the extension limitations and version caveats?

### Takeaway
Do not say CEF has no Chrome extension support: Chrome style has Chrome extension capability. Documented gaps are especially visible when using Alloy or offscreen rendering and when applications want their own extension UI or management.

### Cited Findings
- CEF's maintainer stated that request-context extension functionality can work in Alloy, but functionality depending on Chrome UI, such as toolbars, would not be supported there; windowed Chrome style supports navigating to `chrome://extensions`. This is a December 2024 statement, not a complete current feature test. [CEF issue 3859](https://github.com/chromiumembedded/cef/issues/3859)
- An open issue from January 2025 documents a CEF 130+ app's attempt at silently loading an extension by modifying preferences only worked after restart; this does not prove every programmatic extension-install mechanism is absent. [CEF issue 3877](https://github.com/chromiumembedded/cef/issues/3877)
- A CEF report against version 147.0.10 on Windows describes failures for selected `chrome.tabs` operations in offscreen Alloy, and a crash for `autoDiscardable` only confirmed for the reporter's debug build; the issue is closed and carries M154 milestone. This is an example of integration-sensitive gaps, not a current Linux failure claim. [CEF issue 4256](https://github.com/chromiumembedded/cef/issues/4256)
- CEF master docs say “Extension support is deprecated in M154” specifically under V8 `CefRegisterExtension` JavaScript context extensions, not Chrome WebExtensions. Do not use this sentence to claim browser extensions were deprecated. [CEF JavaScript integration](https://github.com/chromiumembedded/cef/blob/master/docs/javascript_integration.md)
- CEF's issue on programmatic Chrome-style extension management distinguishes chrome://extensions/user/admin management from exposing richer programmatic operations. Its description reflects the 2023 report; recheck current status and API for the chosen release. [CEF issue 3450](https://github.com/chromiumembedded/cef/issues/3450)

### Inferences
- A custom vertical tab strip must maintain coherent identities, active tab, permission scopes, extension action anchors and tab/window events; real Chrome Browser integration eases some but is not proven to be achievable through stock CEF public APIs alone.

### Gaps
- Current Linux results for Chrome Web Store install/update, Chrome style customization, MV3 `chrome.tabs` operations, native messaging and extension popups/sidebars require tests; old issue statements cannot establish current parity.

## What does the original Ardia teach us?

### Takeaway
Original Ardia is direct evidence that a CEF based browser could approximate this user's desired architecture, but it used a **custom patched** CEF 154, not simply upstream `libcef.so`, and later moved away from CEF.

### Cited Findings
- Ardia reports its earlier 0.2.0 era used patched Chrome-style CEF 154.0.28 with real Chrome browser windows and tabs hosted in its React Native views. Its ledger describes custom Chrome extension action, install, tab-history and popup integration. The working tree later migrated to ArdiaCore and then plain Chromium. [Ardia feature parity ledger](https://github.com/mantrakp04/ardia/blob/main/docs/dia-feature-parity.md)
- Original Ardia's engine build docs state its own 18 `cef-*.patch` files and CEF runtime were removed in October 2026, with several carried-over Chromium changes and its own hooks retained. This is evidence of custom integration work, not evidence stock CEF lacks all listed browser services. [Ardia engine build](https://github.com/mantrakp04/ardia/blob/main/docs/engine-build.md)
- On Linux, the current Ardia reference uses a Chromium-native Aura host linked into chrome, with its Web UI hosted in a shell WebContents and Linux-specific hooks; this is different from its old macOS Chrome-style CEF architecture. [Ardia Linux architecture](https://github.com/mantrakp04/ardia/blob/main/docs/linux-port.md)

### Inferences
- Inspecting historical Ardia source (`git show` of prior CEF-era revisions) can uncover concrete CEF extensions that were added for its custom browser features. Such history is a particularly strong project-specific basis for deciding whether one can use unmodified CEF.

### Gaps
- This research did not execute either Ardia or CEF and has not established whether all historical limitations persist in current CEF releases.
