# Plan

## Phase 0: research (in progress)

| Report | Question |
|---|---|
| `research/01-diatweaks-pipeline.md` | How DiaTweaks patches, signs, updates and restores Dia, and where that is weak |
| `research/02-diatweaks-runtime-and-tweaks.md` | How its in-process tweaks change Dia's interface, and which Dia internals they use |
| `research/03-macos-signing-and-hardening.md` | How strict a locally patched app can be made on current macOS |
| `research/04-dia-and-arc-recon.md` | What Dia and Arc are made of, and how hard each item on the Arc list looks |

## Phase 1: design

Write `docs/DESIGN.md` from the four reports: threat model, loader architecture, tweak interface, update and restore flow. Review it before any code.

## Phase 2: loader

Patch, sign, verify, restore. Proven with a tweak that does nothing visible.

## Phase 3: first tweak

One item from the Arc list end to end, including its self-disable check and its test.

## Phase 4: the rest of the Arc list

In priority order, each compared against Arc screenshots.

## Phase 5: package

One-command install, restore, README with tradeoffs, a check that runs against each new Dia version. Then share.
