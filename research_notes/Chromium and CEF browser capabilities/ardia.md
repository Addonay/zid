# Ardia requirements and reference history

## What does the user's plan require?

### Takeaway
The proposed Zig Ardia wants access to Chromium's real browser services and tab semantics while drawing its own native UI; it currently picks an internal native bridge and executable final link, but a separate browser-library boundary is a live user preference rather than an impossibility.

### Cited Findings
- The plan specifies Chromium-owned sandbox, browser services, browser objects, rendering and text input; Zig navigation, tab presentation, settings and layout; zlay plus native Views/Skia; per-page viewport attachment, native input/IME, lifecycle handling, native controls, restoration, and actual Linux runtime proof. It selects `chrome_initial` and non-component build but explicitly marks linking and integration as unimplemented. [Local plan](/home/addo/dev/dm/ardia/PLAN.md:7)
- The reference Linux implementation uses Chromium's `chrome` as application, overlays a WebView shell, has Chromium own Browser/BrowserWindow/TabStripModel, and exposes a privileged native bridge. This is reference architecture, not evidence that the user's planned native Zig UI has been implemented. [Linux port](/home/addo/dev/dm/ardia/.ref/ardia/docs/linux-port.md:7)
- Strong correction to earlier conversation: macOS reference ArdiaCore was a **separate native framework** (`//chrome:chrome_framework`) into which its own layer was linked; it exports Objective-C classes and ArdiaCoreMain, and its host links it directly. A hidden host acceptance run is reported; this does not prove a directly equivalent Linux .so exists or that the specific build is current. [ArdiaCore spike](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:27), [acceptance and limitations](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:76)
- By contrast, reference Linux explicitly says no separate `libardiacore.so`. [Linux port](/home/addo/dev/dm/ardia/.ref/ardia/docs/linux-port.md:7)

### Inferences
- A library boundary over a customized, Chrome-based engine is an established concept in the user's own reference on macOS. On Linux its engineering feasibility, export visibility, startup, licensing, target ABI, process ownership and packaging all require a genuine prototype; its existence on macOS does not imply stock Linux Chrome binaries can be converted trivially.
- A Zig-owned custom UI can choose either direct source integration or a designed reusable wrapper. CEF should be judged against the needed semantics, rather than assuming it cannot implement vertical tabs at all.

### Gaps
- The required tradeoff for the user has not been ranked (Chrome Web Store and extension action UI, native password/autofill dialogs, restoring tabs, PDF, Widevine, OS integration). No CEF-vs-Ardia fixture tests were run.

## Why did reference Ardia move away from CEF?

### Takeaway
The reference team did not find CEF incapable of supporting a browser; its own former CEF application implemented many of the required features. The stated project-specific benefit was direct access to Chromium Browser and TabStripModel semantics, simpler popup/profile plumbing and fewer layers and patches, at the cost of maintaining Chromium-internal integration.

### Cited Findings
- A 2026 Chromium 154-era macOS spike reported CEF in tree changed startup and imposed BrowserView assumptions requiring workarounds for Ardia's host. It described reimplementing app's CEF-facing native logic using direct BrowserWindow, Chrome tabs and native callbacks. [Spike](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:10)
- Its CEF-era approach used OnBeforePopup/OnOpenURLFromTab, an adoption ID and navigation replay for some open requests; the experiment says directly using Chrome's existing new WebContents and TabStripModel retained popup disposition, opener and POST bodies. This is evidence about **their customized historical CEF integration**, not a finding that CEF universally cannot preserve POST/opener. [Spike migration mapping](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:126)
- The historical CEF implementation used hidden WebUI pages driven by `Runtime.evaluate` for some password, autofill, extension, zoom and search functions; ArdiaCore's intended alternative was direct native calls. This describes their app's implementation, not proof that all these features are absent from present-day CEF APIs. [Spike mapping](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:126)
- The reference reports Chromium 154-era original CEF integrations: 37 patches, thousands of CEF-related patch/wrapper lines, versus their own Chrome integration hooks; it cautioned that focus, IME, rendering, cancelled closes and renderer features still needed proof. Their migration does not show that choosing the stock browser removes integration or rebase work. [Spike rebase and size](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:169), [unproven cases](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-spike.md:138)
- The reference says CEF left the tree in version 0.2.31 and retained selected CEF-derived patches. It uses Chromium 157.0.8103.50 plus Helium patches, whereas the user's remote build is stock 160, so code and results are not drop-in proof. [Engine reference](/home/addo/dev/dm/ardia/.ref/ardia/docs/engine-build.md:3), [user plan](/home/addo/dev/dm/ardia/PLAN.md:34)
- Its reference authors report an ArdiaCore vs old CEF regression in which a content-blocking redirect to extension resources behaved differently, but this is their CEF-era patched application and test, not evidence of a universal current CEF limitation. [Reference parity ledger](/home/addo/dev/dm/ardia/.ref/ardia/docs/ardiacore-parity.md:32)

### Inferences
- The reference provides a rich test matrix for a CEF proof of concept: native tab identity and reordering, extension APIs and action popups, opener/POST semantics, multiple profiles, native permissions and browser dialogs, DevTools docking, keyboard/IME and teardown. A measured subset comparison is the right way to distinguish unmet need from implementation effort.

### Gaps
- The referenced historical architecture review commit `2713787d` is not available in the local git object store, so the full original decision record could not be inspected. The present snapshot's spike documents its results and migration rationale; do not invent the missing review's reasoning.

## What do current CEF primary sources say about Ardia's requirements?

### Takeaway
CEF's Chrome style can expose more Chrome-like behavior than the traditional embeddable Alloy style. Their differences, and the gap between a built-in Chrome UI and a custom Zig-hosted viewport, must be tested rather than inferred from an old CEF architecture.

### Cited Findings
- CEF's current tutorial explicitly describes a Chrome style with full Chrome UI and an Alloy style; it supports Views, native and off-screen approaches. [CEF tutorial](https://github.com/chromiumembedded/cef/blob/master/docs/tutorial.md)
- CEF maintainer stated in December 2024 that Alloy-style contexts should support request-context extension functions, but Chrome-UI-dependent extension functionality including toolbar and `chrome://extensions` is not supported in Alloy; a windowed Chrome-style browser can provide the management page. Specific to the style and historical issue; do not say CEF lacks extensions altogether. [CEF issue 3859](https://github.com/chromiumembedded/cef/issues/3859)
- CEF public popup handler supplies origin frame, target URL, requested disposition, user gesture, popup features and configurable creation/cancellation, and CEF also supplies a Views popup callback. This is enough to establish popup hooks exist, not equivalent semantics to the reference's direct WebContents adoption and POST behavior. [CEF lifespan API](https://github.com/chromiumembedded/cef/blob/master/include/cef_life_span_handler.h), [CEF tutorial](https://github.com/chromiumembedded/cef/blob/master/docs/hands_on_tutorial.md)
- Current CEF source distinguishes ownership: Chrome-style WebContents is owned by Browser's TabStripModel, while Alloy's is owned by CefBrowserPlatformDelegateAlloy. This is an implementation detail rather than a promise that all of TabStripModel is exposed by CEF's public C API. [CEF source](https://github.com/chromiumembedded/cef/blob/master/libcef/browser/browser_host_base.h)
- CEF docs on `CefRegisterExtension` saying extensions deprecated in M154 refer to V8 JS injection extensions, not Chrome WebExtensions. [CEF JS integration](https://github.com/chromiumembedded/cef/blob/master/docs/javascript_integration.md)

### Inferences
- Chrome style's full native UI is not automatic evidence that we can replace its tab strip with zlay while preserving every Chrome/extension dialog. Alloy offers custom embedding but has the documented extension UI limitation. The exact boundary is worth a Linux prototype.

### Gaps
- No head-to-head build or tests were performed. CEF master differs in time and APIs from Chromium 160 snapshot on VPS; every result requires a concrete matched CEF release, platform, window style, flags and sample extension.
