# CEF and Chromium runtime, security, media and distribution

## Do security and web rendering fundamentally differ?

### Takeaway
CEF is a Chromium-derived runtime, not merely a page screenshotter or a rendering engine without process isolation. A claim that it lacks Chromium's sandbox, WebGL, or process separation is incorrect. Exact parity depends on version, build flags, integration, and runtime testing.

### Cited Findings
- CEF explicitly supports the Chromium multi-process sandbox on all its supported platforms. CEF's sandbox documentation explains renderer, network and GPU process isolation, and says Linux methods depend on system capabilities. The current CEF CMake template sets `USE_SANDBOX` ON by default. [CEF sandbox setup](https://github.com/chromiumembedded/cef/blob/master/docs/sandbox_setup.md); [CEF CMake defaults](https://github.com/chromiumembedded/cef/blob/master/cmake/cef_variables.cmake.in)
- Chromium's Linux sandbox uses layered isolation mechanisms chosen according to kernel features, including namespaces and seccomp BPF; packaging and system capabilities matter. [Chromium Linux sandbox design](https://chromium.googlesource.com/chromium/src/+/main/sandbox/linux/README.md)
- CEF exposes WebGL browser preference and a request context API with isolated contexts, cookie managers, storage path (empty means in-memory), custom schemes, and cert exception operations. Different request contexts never share a renderer process; same contexts may or may not. [CEF browser types](https://github.com/chromiumembedded/cef/blob/master/include/internal/cef_types.h); [CEF request context API](https://github.com/chromiumembedded/cef/blob/master/include/cef_request_context.h)
- CEF recommended build args explicitly set `enable_background_mode=false` (where comment says enabled by default on desktop), and `is_component_build=false` for binary distribution. This is a concrete build-default behavior difference: Chrome-style CEF embeds do not have Chromium's desktop background-app mode by default, rather than losing the core rendering engine. [CEF GN args](https://github.com/chromiumembedded/cef/blob/master/tools/gn_args.py)

### Inferences
- Existing Chromium browser code is not proof that a supported CEF API exposes the same browser service or UI, or that an app configured the sandbox correctly; ask for runtime validation on intended CEF version, Linux desktop, GPU and Ardia integration style.

### Gaps
- No complete verified list of browser services disabled by the CEF binary's build configuration; no side-by-side browser WPT, permissions, or feature benchmark for CEF versus Chromium 160.

## What about GPU and custom compositor integration?

### Takeaway
CEF does have current APIs for accelerated offscreen rendering, contrary to stale broad claims; actual graphics integration and driver synchronization need version-specific testing. Offscreen embedding involves explicit input and focus handling and may constrain UI style.

### Cited Findings
- `CefRenderHandler::OnAcceleratedPaint` says Linux frames can expose multiple native-buffer planes as file descriptors. A pool owns the buffer and the resource may not be used beyond the callback; clients must reopen each frame and copy into a client-owned texture. [CEF renderer API](https://github.com/chromiumembedded/cef/blob/master/include/cef_render_handler.h)
- CEF's general usage text says offscreen accelerated compositing is unsupported, but the current CEF header above and Linux shared-texture bug demonstrate this passage is stale and contradicted. Do not assert no accelerated OSR based on it. [CEF general usage](https://github.com/chromiumembedded/cef/blob/master/docs/general_usage.md); [CEF Linux shared-texture issue](https://github.com/chromiumembedded/cef/issues/4313)
- CEF issue #4313 describes a Linux CEF 156/master NVIDIA driver race on resize: externally consumed shared textures could be read before rendering completed; issue is closed with a Chromium patch proposed and milestone M158. Presence of closure should not be read as proof any particular binary contains or backports the fix. [CEF issue #4313](https://github.com/chromiumembedded/cef/issues/4313)
- CEF's update guide currently filters Linux OSR tests for focus, pointer, popup, dragging, text selection, touch and pen in headless CI because they need Linux CI investigation. That is a test-coverage qualification, not proof those features fail for users. [CEF update testing guidance](https://github.com/chromiumembedded/cef/blob/master/docs/chromium_update.md)
- CEF supports integrating its message loop with the host (message pump or multithreaded mode on Linux); the host must schedule and respect CEF thread/lifecycle rules. [CEF general usage](https://github.com/chromiumembedded/cef/blob/master/docs/general_usage.md)

### Inferences
- A zlay/SDL_GPU integration could use a supported native window or implement off-screen surface/input plumbing, but neither route is demonstrated by these sources on the target machine and full IME/resize/focus behavior needs experiments.

### Gaps
- Did not verify user's GPU, compositor (Wayland/X11), exact CEF artifact version or real performance/IME behavior. The issue states a former NVIDIA-specific issue, not a general condemnation of GPU support.

## What are the actual multimedia and DRM differences?

### Takeaway
H.264/AAC and DRM are build/distribution and licensing issues, not reliable blanket distinctions between open-source Chromium and CEF. Stock Google Chrome is not an appropriate baseline for claiming features exist in unbranded Chromium.

### Cited Findings
- A CEF maintainer explains that default CEF/Chromium builds have H.264/AAC disabled, and can generally be built with `proprietary_codecs=true ffmpeg_branding=Chrome`; they discuss patent licensing implications. [CEF proprietary codec issue #3559](https://github.com/chromiumembedded/cef/issues/3559)
- CEF maintainer states official CEF builds were not distributed with proprietary codecs for licensing reasons (Nov 2024). The same issue began as purported Widevine breakage but reporter identified codecs as the factor; this is a historic report, not assurance for any current artifact or service. [CEF Widevine and codec issue #3820](https://github.com/chromiumembedded/cef/issues/3820)
- The current CEF GN argument generator sets `enable_widevine=true` and CEF's GN build asserts it, but those settings establish a code path, not the availability, license, authorization or functioning of an actual Widevine module. [CEF GN args](https://github.com/chromiumembedded/cef/blob/master/tools/gn_args.py); [CEF BUILD.gn](https://github.com/chromiumembedded/cef/blob/master/BUILD.gn)
- Chromium's own Linux video documentation explicitly says VA-API is not supported officially although it may be enabled and may work on some configurations; H264 support needs particular build flags. [Chromium Linux VA-API documentation](https://chromium.googlesource.com/chromium/src/+/main/docs/gpu/vaapi.md)

### Inferences
- Neither a stock unbranded Chromium build nor stock CEF builds can be assumed to supply licensed H264/AAC/Widevine; verify the exact artifacts and the target streaming services. Shipping proprietary codecs carries separate legal/business questions.

### Gaps
- Exact codec flags and DRM module availability in the user's running Chromium GN build not checked here; no verified Netflix/Widevine results for target environment or exact current CEF build.

## How do security updates and API versions differ?

### Takeaway
CEF supplies prebuilt binary distributions and release-branch C API versioning, but an application must actively deliver and validate security updates. There may be a delay after a Chromium release, and merely replacing `libcef.so` across arbitrary releases does not guarantee ABI/resource compatibility.

### Cited Findings
- CEF's official README says binary distributions include the files necessary for development and do not require building Chromium; CEF tracks Chromium release branches, vulnerabilities affect corresponding CEF versions, application distributors must keep versions updated, and there may be a delay after Chromium announcements. [CEF README](https://github.com/chromiumembedded/cef)
- CEF's branch documentation states binary builds target specific Chromium versions and CEF API is frozen within a release branch, with bug/security fixes generally applied; master is not recommended for production. [CEF branches and building](https://github.com/chromiumembedded/cef/blob/master/docs/branches_and_building.md)
- CEF's managed installer/update facility in its current build template is Windows-only (`USE_INSTALLER` fails other platforms). Do not claim this gives Linux an automatic updater. [CEF CMake template](https://github.com/chromiumembedded/cef/blob/master/cmake/cef_variables.cmake.in)
- CEF's Linux binary layout involves `libcef.so` plus sandbox support, resource paks, ICU and V8 snapshots and locale files, not a single standalone `.so`. [CEF general usage Linux layout](https://github.com/chromiumembedded/cef/blob/master/docs/general_usage.md)

### Inferences
- Publishing a maintained Linux browser around libcef would require a packaging, dependency and security-update plan; validation must match CEF API/ABI version, architecture, resources and subprocesses.

### Gaps
- No timing SLA for security update delivery, and no reliable guarantee of arbitrary cross-major CEF binary drop-in compatibility was established. The windows installer must not be generalized to Linux.
