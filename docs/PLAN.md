# Plan

| Phase | What | Status |
|---|---|---|
| 0 | Research: how DiaTweaks works and where it is weak; how strict a patched app can be; what Dia and Arc are made of; Arc's look | **Done.** Five reports in `research/` |
| 1 | Design: threat model, loader, add-on, updates | **Done.** `docs/DESIGN.md` |
| 2 | Loader: `arclook apply`, `restore`, `status`, switches; add-on core with requirement checks, safe mode and self-test; test suite | **Done.** 60 checks pass on Dia 1.63.0; independently reviewed, all findings fixed |
| 3 | First tweak end to end | **Written, not yet checked live.** Blocked on a signed-in dev copy |
| 4 | The rest of the Arc list, each compared against Arc screenshots | Blocked on a signed-in dev copy |
| 5 | First real install on the owner's Dia; answer the four open questions in `DESIGN.md` | Waits for the owner |
| 6 | Package for a friend: install instructions, a check against each new Dia version | README is ready; the rest follows phase 5 |

## What unblocks phases 3 to 5

One action by the owner: sign in to the dev copy once (`NEEDS-FROM-OWNER.md`, item 3).

## Order of tweaks once unblocked

1. Check `sidebarDoubleClick` in a live window.
2. Hide AI buttons and upsells (item 7): easy, and it shows the hide-a-view pattern.
3. Page card (item 5).
4. Sidebar look (item 4).
5. ⌘T command bar (item 2).
6. URL in the sidebar (item 1): the hardest, done last so the patterns it needs already exist.
7. Little Arc (item 6).
