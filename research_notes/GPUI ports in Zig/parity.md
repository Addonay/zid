# GPUI parity and close Zig candidates

## What does a near-1:1 GPUI clone need to match?

### Takeaway
GPUI is a framework and app lifecycle, not merely a chainable div API. A meaningful near-1:1 claim should identify a specific upstream revision and compare entities, view lifetimes, notifications, rendering/layout, event dispatch, executors, platform services and supported runtime platforms; source names and individual screenshots alone are narrower evidence.

### Cited Findings
- At local reference commit `67c513c8a17dc04f6b49f28c390305ea56fd2d8b`, GPUI describes retained app-owned entities, views that build elements each frame, low-level elements, styling, actions, platform services and event-loop-integrated asynchronous execution. It explicitly warns GPUI is pre-1.0 with breaking changes. Its README documents macOS, Linux/FreeBSD and Windows backends. — [GPUI README at reference revision](https://github.com/zed-industries/zed/blob/67c513c8a17dc04f6b49f28c390305ea56fd2d8b/crates/gpui/README.md)
- GPUI reserves an entity slot before invoking the constructor with its downgraded handle; entity handles are reference counted, and dropping the final handle queues release. — [GPUI App::new](https://github.com/zed-industries/zed/blob/67c513c8a17dc04f6b49f28c390305ea56fd2d8b/crates/gpui/src/app.rs#L3484-L3500), [GPUI entity map](https://github.com/zed-industries/zed/blob/67c513c8a17dc04f6b49f28c390305ea56fd2d8b/crates/gpui/src/app/entity_map.rs#L440-L457)

### Inferences
- The reference must be versioned: GPUI evolves and its exact exposed API and platform capabilities vary by revision. API similarity, visual fidelity, behavior, platform coverage and performance are different metrics.

### Gaps
- No exhaustive shared parity suite or cross-framework runtime comparison was located or run during this source-led review.

## Is Addonay/zui a positive Zig port, and how close is it?

### Takeaway
Yes: Zui explicitly identifies itself as GPUI ported to Zig, with a direct focus on its design and public API, and is an independent implementation rather than a binding to the Rust framework. Its own documented status demonstrates real scope and meaningful remaining limitations; it does not establish full functional parity.

### Cited Findings
- [Zui README at local HEAD fe252c3](https://github.com/Addonay/zui/blob/fe252c341067fc0c78709032ee09c2751c2786a8/README.md) says GPUI was ported to Zig and lists entity-owned state, per-frame view rendering, Tailwind-style styling, flex/grid, actions, key bindings, focus and GPU scenes. It explicitly documents language differences including listeners, updates and explicit `entity.release(cx)`.
- [Zui project status at fe252c3](https://github.com/Addonay/zui/blob/fe252c341067fc0c78709032ee09c2751c2786a8/AGENTS.md) says about 91% of GPUI functions **worth porting exist by name**, every GPUI example except `layer_shell` and `a11y` was ported, and Linux X11/Wayland are the supported platform focus; macOS, Windows and web platform backends were not started. This is the project’s own selected-name count, not an externally verified fraction of full API, behavioral or visual parity. The tracker the status references, `todo.md`, is not in the inspected checkout.
- Zui’s [build manifest](https://github.com/Addonay/zui/blob/fe252c341067fc0c78709032ee09c2751c2786a8/build.zig.zon) pins Zig-side text/layout packages cozmic and zafi, and the [source root](https://github.com/Addonay/zui/blob/fe252c341067fc0c78709032ee09c2751c2786a8/src/zui.zig) imports local Zig modules; no Rust GPUI dependency appears in that manifest. Its own project documentation describes the locally implemented renderer and backend integration. — [Zui architecture notes](https://github.com/Addonay/zui/blob/fe252c341067fc0c78709032ee09c2751c2786a8/AGENTS.md)

### Inferences
- It is a strong positive control for a close API-oriented GPUI port, but its own user-facing differences and documented platform omissions rule out claiming literal cross-platform 1:1 parity. Whether it meets a particular person's 'almost 1:1' threshold depends on which capabilities and platforms are required and tested.

### Gaps
- The 91% figure was not independently reproduced; no present-turn build, example, desktop runtime, or comparison test was run. The description tracks the local checkout, and may not capture developments beyond that commit.

## Is arya-s/zapui another GPUI-like Zig implementation?

### Takeaway
Yes. ZapUI is a separate Zig implementation with substantial explicit GPUI inspiration, a close div API, and evidence of ported visual examples. Source inspection shows important application and entity-lifecycle differences, so its existence is not proof of an almost-1:1 GPUI clone.

### Cited Findings
- [ZapUI README](https://raw.githubusercontent.com/arya-s/zapui/main/README.md) calls the project a Zig UI framework inspired by GPUI; [the package manifest](https://raw.githubusercontent.com/arya-s/zapui/main/build.zig.zon) declares Zig 0.15.0 minimum, FreeType, HarfBuzz, GLFW/OpenGL and Win32 bindings, not a GPUI Rust dependency. Its [root module](https://raw.githubusercontent.com/arya-s/zapui/main/src/zapui.zig) provides Zig implementations of app/entity, layout, scene, views and renderers; this is a separate implementation rather than a Zig wrapper of Rust GPUI.
- [ZapUI's div source](https://raw.githubusercontent.com/arya-s/zapui/main/src/elements/div.zig) explicitly says its div API is designed to match GPUI and implements methods such as `.flex()` and `.flex_col()`. [Its project porting guide](https://raw.githubusercontent.com/arya-s/zapui/main/.pi/skills/port-gpui/SKILL.md) maps shared methods, but explicitly says GPUI direct string children must be wrapped in a div in ZapUI.
- [ZapUI App.new](https://raw.githubusercontent.com/arya-s/zapui/main/src/app.zig) passes `EntityId.invalid` to the builder and inserts the object afterward; its `Context.handle` is documented as valid only after insertion. By contrast, GPUI reserves a handle before invoking the builder. — [GPUI App::new](https://github.com/zed-industries/zed/blob/67c513c8a17dc04f6b49f28c390305ea56fd2d8b/crates/gpui/src/app.rs#L3484-L3500)
- [ZapUI Entity](https://raw.githubusercontent.com/arya-s/zapui/main/src/entity.zig) is a typed generational ID; [App.remove](https://raw.githubusercontent.com/arya-s/zapui/main/src/app.zig) explicitly removes stored entities and observers. GPUI's [AnyEntity Drop](https://github.com/zed-industries/zed/blob/67c513c8a17dc04f6b49f28c390305ea56fd2d8b/crates/gpui/src/app/entity_map.rs#L440-L457) decrements a reference count and queues removal on the final reference. This is a source-visible lifecycle difference, not just different syntax.
- [ZapUI platform source](https://raw.githubusercontent.com/arya-s/zapui/main/src/platform/platform.zig) selects GLFW by default and exposes a separate Win32 backend explicitly; its [root documentation](https://raw.githubusercontent.com/arya-s/zapui/main/src/zapui.zig) describes an embeddable OpenGL context/input forwarding path and exports D3D11 renderer modules. These are architecture statements, not evidence that every backend works across its target OS at runtime.
- [Project handoff](https://raw.githubusercontent.com/arya-s/zapui/main/HANDOFF.md) reports one shadow example matched closely in an animated screenshot comparison. [Porting guide](https://raw.githubusercontent.com/arya-s/zapui/main/.pi/skills/port-gpui/SKILL.md) describes comparing screenshots and reporting percentage of shared UI methods for individual examples. These are project reports and do not establish whole-framework semantic or visual parity.

### Inferences
- ZapUI is a real independent candidate, materially closer than a generic GPUI-inspired graphics toolkit in its div names and example workflow, but its entity construction and lifetime differences establish that this inspected core is not 1:1 GPUI behavior. No defensible percentage of entire GPUI coverage follows from the available evidence.

### Gaps
- Only selected online `main` files were reviewed; no fixed ZapUI HEAD SHA, full source audit, build or desktop runtime validation was obtained. Uninspected modules could contain additional capabilities. The shadow comparison was not independently reproduced.

## Is plyght/zpui a separate GPUI port, and how close does it appear?

### Takeaway
Yes. This is a significant additional direct Zig port: its root explicitly identifies zeronsh's standalone GPUI fork as the source, and its core source and documentation describe broad GPUI-style functionality including reference-counted entity semantics. It is a serious candidate for a close port; a complete or almost-complete compatibility finding requires a versioned feature and runtime audit.

### Cited Findings
- [zpui root module](https://raw.githubusercontent.com/plyght/zpui/main/src/zpui.zig) describes a GPU-accelerated Zig port of zeronsh/zui, and exports App, Context, entities, weak handles, tasks, actions, keybindings, Window, elements, focus, input and platform modules. [zeronsh/zui](https://github.com/zeronsh/zui) identifies itself as a standalone Rust GPUI extraction. This means plyght/zpui is an independent implementation of a GPUI fork, rather than Rust GPUI language bindings.
- [zpui core docs](https://raw.githubusercontent.com/plyght/zpui/main/docs/core-model.md) expressly call the reactive core a port of GPUI, and claim refcounted strong/weak handles, effect flushing, observers, subscriptions, key dispatch and a task executor. [zpui entity source](https://raw.githubusercontent.com/plyght/zpui/main/src/app/entity.zig) corroborates slot strong counts, lease flags and deferred final release; unlike the upstream Rust implementation, Zig strong handles must be explicitly retained and released. The code keeps the value in place with a lease flag while the Rust version moves the entity out while updating, according to its source comments. See also [GPUI entity drop](https://github.com/zed-industries/zed/blob/67c513c8a17dc04f6b49f28c390305ea56fd2d8b/crates/gpui/src/app/entity_map.rs#L440-L457).
- [zpui element docs](https://raw.githubusercontent.com/plyght/zpui/main/docs/elements.md) show `App`, entity-backed views, styled Div methods, native string children, interaction and frame invalidation. They claim roughly 2,300 generated Styled methods; this is a project claim, not an independently measured percentage of GPUI.
- [zpui build script](https://raw.githubusercontent.com/plyght/zpui/main/build.zig) wires Linux, macOS and Windows platform integration and Vulkan, Metal and D3D11 renderer paths; [Linux source](https://raw.githubusercontent.com/plyght/zpui/main/src/platform/linux/linux.zig) describes Wayland/X11 and Vulkan, [macOS source](https://raw.githubusercontent.com/plyght/zpui/main/src/platform/mac/mac.zig) AppKit/CoreText/Metal, and [Windows source](https://raw.githubusercontent.com/plyght/zpui/main/src/platform/windows/windows.zig) Win32/DirectWrite/D3D11. These files establish code paths exist, not that their full behavior runs correctly or equals GPUI on those systems.
- [zpui layout source](https://raw.githubusercontent.com/plyght/zpui/main/src/layout/layout.zig) describes its own pure-Zig flex/block implementation replacing Taffy. Its [manifest](https://raw.githubusercontent.com/plyght/zpui/main/build.zig.zon) requires Zig 0.17 and declares no package dependency on Rust GPUI. [Core docs](https://raw.githubusercontent.com/plyght/zpui/main/docs/core-model.md) describe Zig async jobs in place of Rust async closures and explicitly managed handles.
- Documentation staleness warning: [elements docs](https://raw.githubusercontent.com/plyght/zpui/main/docs/elements.md) list a11y and external file drag payloads as unported, but [current a11y source](https://raw.githubusercontent.com/plyght/zpui/main/src/a11y.zig) describes accessibility trees plus macOS and Linux bridge code, and [external_paths.zig](https://raw.githubusercontent.com/plyght/zpui/main/src/window/external_paths.zig) implements external file-path payload handling. Do not treat either outdated omission as proof of current absence; neither code path was runtime tested here.

### Inferences
- Unlike an inspiration-only project, zpui is an additional direct GPUI-family port and may meet someone's practical definition of 'almost 1:1'; current evidence supports calling it the strongest separate candidate found, not a verified percentage or guarantee of parity. It should be presented prominently rather than buried among generic alternatives.

### Gaps
- Source links are to `main`; no fixed commit, complete API inventory, compatibility suite, example reproduction, or desktop runtime tests were obtained. Some project docs conflict with current source, so status claims need commit-specific verification. It is not established that the project is wholly independent of the user or their organizations solely from its repository owner.

## Is DaviRain-Su/zgpui another 1:1 port?

### Takeaway
Zgpui is an independent GPUI-inspired Zig framework with meaningful breadth, but its own roadmap explicitly disclaims line-for-line GPUI matching, and its app state API differs materially.

### Cited Findings
- [zgpui README](https://github.com/DaviRain-Su/zgpui) describes architecture following GPUI's element/scene/entity/context concepts, with a separate base-gpui-inspired component layer. It describes GLFW/AppKit, wgpu, Yoga, text and accessibility layers, and targets macOS, Linux and Windows builds; its Windows CI has no GPU, so build/test alone is not live GPU proof.
- [zgpui app source](https://raw.githubusercontent.com/DaviRain-Su/zgpui/main/src/app.zig) describes a copyable typed entity ID held by the app, explicit release, direct mutation and explicit notification, contrasting GPUI's closure-based update and reference-counted handles.
- [zgpui roadmap](https://raw.githubusercontent.com/DaviRain-Su/zgpui/main/docs/ROADMAP.md) classifies the initial milestone as usable for prototypes, names matching GPUI line-for-line a near-term non-goal, and lists full Linux GLFW IME as blocked.

### Inferences
- It is a useful GPUI-shaped Zig option and is not a wrapper around GPUI, but neither its explicit goal nor its described lifecycle supports claiming it a 1:1 API/behavior clone.

### Gaps
- No independent runtime build, platform test or complete feature inventory was performed; upstream docs may change.

## Which similarly named or inspired projects are not additional Zig clones?

### Takeaway
Names and references to GPUI can be misleading: one Zui is a Rust fork, while another Zig toolkit borrows selected GPUI ideas and uses a different base architecture.

### Cited Findings
- [zeronsh/zui](https://github.com/zeronsh/zui) calls itself an extracted standalone GPUI Rust workspace and lists Cargo workspace/crates, not a Zig port. This is different from Addonay/zui.
- [justrach/nanoui](https://github.com/justrach/nanoui) describes a Zig desktop/mobile toolkit whose original core was ported from mygo and credits GPUI for individual features including method-chain styling, virtualized uniform lists, glyph atlases and shadows. It is evidence of inspiration, not of a GPUI-compatible whole-framework implementation.
- [Roc Signals](https://github.com/lukewilliamboswell/roc-signals) describes a shared Zig engine alongside a separate Rust GPUI host. Presence of Zig and GPUI in one project therefore does not mean GPUI itself was ported to Zig.

### Inferences
- Independent searches cannot prove that no other GitHub repository exists; the strongest defensible formulation is that the newly found zpui is a strong additional direct port, but we cannot verify a numeric or complete parity claim from this source review.

### Gaps
- Searches are limited by indexing, terminology and inaccessible GitHub search/API endpoints; unindexed/private work and later updates are outside this review.
