# Independent GPUI-related Zig ecosystem discovery

## Which independent projects merit attention as possible GPUI ports?

### Takeaway
ZapUI is the strongest low-visibility independent lead found in this search: its own documentation describes GPUI-inspired Zig UI and a workflow to port GPUI examples and compare them. This establishes a concrete relationship and a candidate for source-level parity investigation, not proof of a 1:1 or near-1:1 clone. Nanoui and Gooey also explicitly credit GPUI, but describe frameworks with their own origins/designs.

### Cited Findings
- [arya-s/zapui](https://github.com/arya-s/zapui) describes itself as a Zig UI framework directly inspired by GPUI, Apache-2.0, with Zaffy described as a Zig port of Taffy. Its public repository listed 0 stars and no topics when inspected; it has src, examples, and docs, so lack of discovery via popularity or topic filters should not be taken as nonexistence. — [ZapUI README](https://raw.githubusercontent.com/arya-s/zapui/main/README.md); [repository listing](https://github.com/arya-s/zapui)
- Its own example-porting instructions describe a GPUI-to-ZapUI Win32/D3D11 port workflow and code/screenshot comparisons. They explicitly identify a GPUI/ZapUI string-child difference and describe an example's method-name-overlap score; the score is for that example, not feature, behavior, or whole-framework parity. — [ZapUI port-gpui instructions](https://raw.githubusercontent.com/arya-s/zapui/main/.pi/skills/port-gpui/SKILL.md)
- Its handoff asserts one GPUI shadow example was ported with accurate rendering; this is an author claim and was not independently reproduced in this research. — [ZapUI handoff](https://raw.githubusercontent.com/arya-s/zapui/main/HANDOFF.md)
- [justrach/nanoui](https://github.com/justrach/nanoui) is a Zig desktop/mobile UI framework whose README says it began as a Zig port of mygo's core; it credits GPUI for fluent element styling, virtualized lists, caching, atlas glyphs and shadows, and separately credits GPUI Motion and GPUI Kit. Its own declared origin and feature borrowing make it an adjacent candidate, not documented evidence of a whole-GPUI port. The project says its native UI targets several platform renderers and requires Zig 0.17.0; no compatibility tests were independently run. — [nanoui README](https://github.com/justrach/nanoui)
- [hunghg255/myzig](https://github.com/hunghg255/myzig) appeared under GitHub's GPUI/Zig topic filter; its README says it was called nanoui and keeps an old `nanoui` module export. Treat it as related lineage, not an additional independent GPUI port. — [myzig README](https://github.com/hunghg255/myzig)
- [duanebester/gooey](https://github.com/duanebester/gooey) describes a GPU-accelerated Zig UI framework with its own API and lists GPUI alongside Clay and Ghostty as inspiration. Its README claims support for multiple platforms and Zig 0.17.0 or newer. These are project claims, not a tested parity result. — [Gooey README](https://github.com/duanebester/gooey)
- [kit-lang/packages/kit-zgpui](https://gitlab.com/kit-lang/packages/kit-zgpui) was discovered on GitLab by its `zgpui` alias. Although the name can suggest Zig, its own README identifies Kit `.kit` implementation, Kit imports and raylib; it describes primitive drawing, input and flexbox-inspired nodes and says rounded rectangles currently fall back to plain rectangles. This is not a Zig GPUI port on the evidence inspected. — [GitLab project](https://gitlab.com/kit-lang/packages/kit-zgpui); [README](https://gitlab.com/kit-lang/packages/kit-zgpui/-/raw/main/README.md)
- A further false positive is [gpui-ghostty](https://github.com/Xuanwo/gpui-ghostty): its README says the UI uses GPUI from Zed while Zig builds Ghostty's VT core. A mixed Zig/GPUI project is not thereby a Zig implementation of GPUI. — [gpui-ghostty README](https://github.com/Xuanwo/gpui-ghostty)

### Inferences
- ZapUI's explicit author-provided mapping and example-porting workflow make it worth a deeper component-by-component assessment, but a screenshot or overlapping fluent methods cannot establish matching application, entity, event, platform, accessibility, text or rendering behavior.
- The project title and topic labels alone are unreliable: `zgpui` is Kit, `myzig` is nanoui lineage, and GPUI+Zig may mean two distinct components.

### Gaps
- This research did not build or run any candidate, establish pinned source revisions, measure visual/behavioral equivalence, or audit a complete GPUI feature surface. Current repository pages can change.
- Independent undocumented work, other languages' bindings to original Rust GPUI, private projects, unindexed public forges, and aliases that do not mention GPUI remain possible. No universal absence claim is justified.

## How broad was discovery, and what constrained it?

### Takeaway
Multiple discovery routes surfaced useful leads beyond an ordinary GPUI-name search, including a zero-star repository, a GitLab alias, and GitHub topic filtering. Forge restrictions and dynamically rendered indexes leave material blind spots.

### Cited Findings
- Searches included `"GPUI" "Zig" port UI framework`, `"GPUI" "Zig" framework clone port zed gui`, `"arya-s/zapui"`, `"gpui" "zig" site:gitlab.com`, `site:ziggit.dev "gpui"`, and the Chinese query `zig gpui 移植 框架`. The `arya-s/zapui` query surfaced a [third-party directory](https://skills.rest/skill/port-gpui) linking to the source's own porting instructions; GitLab site search surfaced its [topic listing](https://gitlab.com/explore/projects/topics/gpu) and the Kit alias examined above.
- The [GitHub gpui topic filtered to Zig](https://github.com/topics/gpui?l=zig) displayed three matching public repositories when inspected. This is a topic-tagged subset, not a comprehensive source search: ZapUI itself had no topics on its [repository page](https://github.com/arya-s/zapui).
- The [Zigistry landing page](https://zigistry.dev/) advertised a search index of 500+ Zig libraries, but the fetched text did not expose a usable GPUI search result; simple text absence on that page cannot establish registry-wide absence. [zig.pm](https://zig.pm/) returned no readable text through the web tool.
- A direct [GitLab `zapui` project search](https://gitlab.com/api/v4/projects?search=zapui) returned an empty array at inspection, but the broader `gpui` API request timed out. The [GitLab topic page](https://gitlab.com/explore/projects/topics/gpu) did reveal Kit's `kit-zgpui`.
- Codeberg and SourceHut domain-restricted searches were blocked by robots controls in the browsing tool, and direct Codeberg search/API and SourceHut explore access also failed. The [GitLab explore page](https://gitlab.com/explore/projects?search=gpui) exposed only its heading through the tool.
- A multilingual result on editor attempts distinguishes a Zig editor clone built on DVUI from its author's separate Rust/GPUI prototypes, illustrating another terminology trap. — [author's account](https://www.strainovic-it.ch/en/open-source/editor-suche/)

### Inferences
- Search engines, topic tags and registries have different coverage and substantial discovery bias; the 0-star ZapUI and GitLab Kit alias show why cross-checking upstream project documents matters.

### Gaps
- No successful full-text or exhaustive code search was possible on Codeberg or SourceHut; dynamically loaded Zig registry search could not be verified. Community discussion searches did not reveal another documented independent Zig GPUI clone, but do not cover private Discords, all forums, or every language.
