# GitHub-native discovery of GPUI ports in Zig

## Are there independent near-1:1 GPUI ports?

### Takeaway
Independent leads include [arya-s/zapui](https://github.com/arya-s/zapui), [DaviRain-Su/zgpui](https://github.com/DaviRain-Su/zgpui), and [plyght/zpui](https://github.com/plyght/zpui). ZapUI is an obscure GPUI-inspired Zig implementation with an explicit example-porting and visual-comparison workflow. Its documentation demonstrates ambitions and an example, but does not establish overall 1:1 parity; absence of an independent full clone cannot be established from the available searches.

### Cited Findings
- ZapUI's own README identifies it as a Zig UI framework inspired by GPUI and says its Zaffy layout engine ports Taffy. Its GitHub page showed zero stars, zero forks, no topics, and 80 commits when viewed on November 24, 2026. — [ZapUI repository](https://github.com/arya-s/zapui)
- ZapUI's handoff claims GPUI's shadow example was ported and describes D3D11/scene/layout work and screenshot comparisons. This is a claim about one example, not a measurement of complete GPUI coverage. — [ZapUI handoff](https://github.com/arya-s/zapui/blob/main/HANDOFF.md)
- The user's repository explicitly claims GPUI design and API goals: App-owned entities, rendering elements, styled builders, layout, actions, key bindings, focus and scene primitives. Its page showed zero stars/forks and no topics at inspection time. This serves as a discovery blind-spot example, not as an independent candidate. — [Addonay/zui](https://github.com/Addonay/zui)
- [Gooey](https://github.com/duanebester/gooey) is an independent Zig GPU UI framework. Its documentation names GPUI among multiple inspirations and shows a different app API built around `gooey.App`, `gooey.Cx`, and `gooey.ui`, with compile-time resource budgets; it does not claim a GPUI clone. — [Gooey README](https://github.com/duanebester/gooey)
- [nanoui](https://github.com/justrach/nanoui) credits GPUI for method chains, a virtualized list, caching/atlas and Gaussian shadows, but says its architecture began as a Zig port of mygo. Its example renders through `ui.Context` and `ui.div(c)`, so superficial styled-builder similarity does not establish API parity. — [nanoui README](https://github.com/justrach/nanoui); [third-party notices](https://github.com/justrach/nanoui/blob/main/THIRD_PARTY_NOTICES.md)
- [hunghg255/myzig](https://github.com/hunghg255/myzig) appears as a separate low-star GitHub topic result, but its README says myzig was called nanoui and retains its old module import; treat it as a nanoui-derived project rather than another independent GPUI port. The visible GitHub page does not establish a formal fork relation. — [myzig README](https://github.com/hunghg255/myzig)

### Inferences
- ZapUI is a meaningful, independently owned GPUI-adjacent candidate worth direct source-level comparison; a shadow demonstration alone is insufficient to call its complete architecture or runtime a near-1:1 clone.
- Nanoui and Gooey are relevant alternatives and sources of ideas, not evidence of complete GPUI translation. Myzig should not be double-counted as a separate independent implementation.

### Gaps
- This investigation did not build, execute, or systematically compare the source APIs of any candidate; another investigator is checking ZapUI's code and parity.
- No exhaustive code search or GitHub-wide completeness claim is justified: private repositories, unindexed content, forks, and projects without descriptive README/topic metadata may exist.

## What did GitHub-native discovery cover and where did access fail?

### Takeaway
The public GitHub topic page and individual repository pages were accessible, including a zero-star lead supplied independently. Direct unauthenticated GitHub REST repository and commit searches succeeded after read-only network escalation. GitHub code search was unavailable, so searches did not cover unindexed repositories comprehensively.

### Cited Findings
- GitHub's [gpui topic filtered by Zig](https://github.com/topics/gpui?l=zig) reported three matching repositories: myzig, clipz and calix at inspection time. A topic page is a self-selected classification, and both [ZapUI](https://github.com/arya-s/zapui) and [Addonay/zui](https://github.com/Addonay/zui) have no topics, so they do not appear there.
- [Clipz](https://github.com/DuarteFaria/clipz) is a mixed-language app: its README identifies its Zig backend and its Rust GPUI frontend. It is not a Zig GPUI implementation.
- The topic page describes [calix](https://github.com/gnu6dotlive/calix) as a package manager historically forked from Shelly, not a UI toolkit. Direct repository page timed out; no further source comparison was possible. — [GitHub GPUI topic](https://github.com/topics/gpui?l=zig)
- [ZapUI](https://github.com/arya-s/zapui) and [Addonay/zui](https://github.com/Addonay/zui) pages each displayed zero GitHub forks at inspection. GitHub fork network pages were blocked, and neither zero public GitHub forks nor blocked network views prove absence of detached copies.

### Inferences
- The topic listing undercounts GPUI-adjacent Zig projects even before considering private projects or renamed/sparsely described repositories.

### Gaps
- `gh auth status` reported the locally configured token invalid; `gh api 'search/repositories?q=gpui+language%3AZig&per_page=100'` failed with `error connecting to api.github.com`. The web tool also rejected the direct API search and fork endpoints as inaccessible, and GitHub web repository/code searches as restricted URLs. Subsequently, the same public API was reached successfully after read-only network escalation, without credentials; see the results below.
- A public web search used `github zig "gpui" port zed`, `github zig gpui clone zed`, `site:github.com "gpui" "zig" port`, `github gpui zig toolkit`, `"gpui" "zig" "ported" github ui`, `"gpui" "zig" "port" "ui" github`, `"gpui" "Zig" "port of" UI github`, `"gpui" "Zig" "framework" github -nanoui -Addonay`, `"arya-s/zapui" fork GPUI Zig`, and `"zapui" "gpui" zig`. These retrieved Gooey, nanoui and topic material; ZapUI itself was provided by a parallel researcher. Index-based search is not exhaustive and cannot answer the user's explicit unindexed-repository condition.
- ZapUI fork-network and contributors pages were restricted. Its author profile was opened but did not establish a further relevant derivative or dependent. GitHub dependency/commit/code search results were not available, so this portion remains unverified.

### Follow-up: unauthenticated GitHub REST results

- Repository search query `gpui in:name,description,readme language:Zig`, `per_page=100`, returned 29 repositories with `incomplete_results: false` on November 24, 2026. This concerns GitHub’s indexed name, description, and README fields and primary language classifier, not all public code; API results included ZapUI and Addonay/zui. Search endpoint: https://api.github.com/search/repositories?q=gpui%20in%3Aname%2Cdescription%2Creadme%20language%3AZig&per_page=100
- [zgpui](https://github.com/DaviRain-Su/zgpui) has three stars and one fork, and claims an element/scene/entity/context architecture following GPUI, with a base-gpui component layer. It uses Yoga layout and Zig 0.16; its own description calls it inspired, not an exact port.
- [zpui](https://github.com/plyght/zpui) has no visible README on main, and describes itself as `(Zig)GPUI`; the repository lists 168 commits and src, docs, examples, tests and vendor directories. It showed zero stars/forks. It is a promising independent lead, but the landing page provides no parity evidence.
- [dgpui](https://github.com/DaviRain-Su/dgpui) is a zero-star educational mini-GPUI by the author of zgpui. Its Chinese README contains contradictory status statements: one passage says most layers are plans while a later table marks several implemented. The extent therefore needs code inspection.
- [zig-uikit](https://github.com/hivepaas/zig-uikit) says its retained, mutable element tree deliberately differs in reactive granularity from GPUI and compares itself with GPUI. [zigui](https://github.com/qoinly/zigui) credits GPUI for ideas, also cites Clay, and explicitly lists missing accessibility, IME and multiple layout properties. Neither README claims full GPUI parity.
- [vibeunion/native-ui](https://github.com/vibeunion/native-ui) says its GPUI ecosystem component surface is not GPUI runtime dependency or API-compatibility claim. [abishek77s/myzig](https://github.com/abishek77s/myzig) states it began as a port of MyGo's native UI, not GPUI, and borrows ideas from gpui-fast.
- Commit query `"GPUI port"`, `per_page=100`, returned 1,002 total hits and `incomplete_results: false`; only the first 100 were fetched. It includes [Addonay/zui core framework commit](https://github.com/Addonay/zui/commit/71929ca7d8167f4f4df08b7c3b63a6a5f302efc4) amid many application migrations to GPUI, so the count is not a count of GPUI-to-Zig ports. Search endpoint: https://api.github.com/search/commits?q=%22GPUI%20port%22&per_page=100
- No repository content or code was built or source-audited in this follow-up; published project descriptions and source trees are leads, not verified claims of completion.
