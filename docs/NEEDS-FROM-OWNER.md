# Needs from the owner

Things only the owner can do or decide. Work continues without them; each entry says what is blocked until it is answered.

| # | Need | Why | Blocks | Status |
|---|---|---|---|---|
| 1 | Arc screenshots or screen recordings, if any exist (sidebar, command bar, Little Arc, a full window in light and dark) | Arc is switched off, so we cannot take new ones; the look is matched against these | Nothing | answered 2026-12-27: owner has none; work from public information |
| 2 | Confirm before the tweaked Dia replaces the everyday Dia | All development happens on a separate copy with its own empty profile, so the real Dia and its data are never touched. Switching over is the owner's call | The final switch-over only | agreed 2026-12-27; still asks before switching |
| 3 | **Sign in to the development copy of Dia, once.** Run `scripts/dev.sh build && scripts/dev.sh run` from the project folder, sign in with your Dia account in the window that opens, get to a normal browser window, then leave it open or quit it | A fresh Dia shows only an account sign-in screen. Every visual tweak has to be built and checked against the real sidebar, toolbar and command bar, and those do not exist until someone is signed in. We do not bypass the sign-in. This also answers an open question: whether a re-signed Dia can stay signed in at all, since it loses access to the vendor's protected keychain group | Building and checking every visual tweak (phases 3 and 4). The loader, updater, safety core and docs do not depend on it | **open — highest priority** |
| 4 | Decide what to do about Dia's own "Dia has been modified" notice | Dia checks itself and shows this notice with a "Don't show this again" box when it is modified. It also reports the modification to The Browser Company's telemetry. Our default: leave both alone (you tick the box once per change; we never hide ourselves from the vendor). Say if you want something different | Nothing | open |
