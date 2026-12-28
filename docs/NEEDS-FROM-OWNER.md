# Needs from the owner

Things only the owner can do or decide. Work continues without them; each entry says what is blocked until it is answered.

| # | Need | Why | Blocks | Status |
|---|---|---|---|---|
| 1 | Arc screenshots or screen recordings, if any exist (sidebar, command bar, Little Arc, a full window in light and dark) | Arc is switched off, so we cannot take new ones; the look is matched against these | Nothing | answered 2026-12-27: owner has none; work from public information |
| 2 | Confirm before the tweaked Dia replaces the everyday Dia | All development happens on a separate copy with its own empty profile, so the real Dia and its data are never touched. Switching over is the owner's call | The final switch-over only | **open — next step.** See "Switching over" below |
| 3 | **Sign in to the development copy of Dia, once.** Run `scripts/dev.sh build && scripts/dev.sh run` from the project folder, sign in with your Dia account in the window that opens, get to a normal browser window, then leave it open or quit it | A fresh Dia shows only an account sign-in screen. Every visual tweak has to be built and checked against the real sidebar, toolbar and command bar, and those do not exist until someone is signed in. We do not bypass the sign-in. This also answers an open question: whether a re-signed Dia can stay signed in at all, since it loses access to the vendor's protected keychain group | Building and checking every visual tweak (phases 3 and 4). The loader, updater, safety core and docs do not depend on it | done 2026-12-27 |
| 4 | Decide what to do about Dia's own "Dia has been modified" notice | Dia checks itself and shows this notice with a "Don't show this again" box when it is modified. It also reports the modification to The Browser Company's telemetry. Our default: leave both alone (you tick the box once per change; we never hide ourselves from the vendor). Say if you want something different | Nothing | open |
| 5 | Your friend's GitHub username, or invite them yourself | The repository is private at github.com/danicode12/dia-arc-tweaks. They need access to clone it. Best sent after the visual tweaks exist | Sharing only | open |
| 6 | Optional tidy-up: delete the `com.dia.instance.*.plist` files in `~/Library/Preferences` | Each isolated test copy of Dia leaves one small settings file there (Dia names them after the test folder). They are not used by your real Dia and are harmless | Nothing | open |
| 7 | Look at the dev copy with all tweaks on and say what feels wrong | `scripts/dev.sh run all` opens it. Everything so far was checked by screenshot and test clicks, not by a person using it | Polish | open |
| 8 | Confirm five exceptions to "tweaks never read anything" | To show the address in the sidebar, `sidebarAddress` reads the address Dia already shows in its toolbar. To open your pick in a new tab, `newTabCommandBar` takes the one address Dia is about to load from the command bar and hands it straight back to Dia. To show "New Tab" for Dia's "New", `sidebarMetrics` checks whether a sidebar label says exactly "New", and measures how wide each tab title is in the larger font. To make command bar suggestions 14 point, `plainCommandBar` takes each suggestion's text as Dia styled it and sets it again with larger fonts. To offer "Switch to Tab", `commandBarOpenTabs` reads the titles and icons of the tabs in your sidebar and the title of each command bar suggestion, and compares them. None of this is stored, logged or sent anywhere. If you would rather not have one, leave that tweak off | Nothing | open |
| 9 | Pick your theme colour in Dia | Arc's colour wash is built into Dia: Settings → Profiles → your profile → Theme Color, then click the selected colour again and turn the knob up to the ★. The dev copy is set to purple at full intensity as an example; your everyday Dia keeps whatever you choose there | Nothing | open |
| 10 | Try five things with a real mouse in the dev copy | They were tested by calling Dia's own handlers or by test clicks sent while the dev copy stayed in the background, which cannot stand in for a real click everywhere: (a) click "+ New Tab" in the sidebar, (b) double-click empty sidebar space, (c) the "+" at the bottom right of the sidebar and each item in its menu, (d) the dot at the bottom middle (profile switcher), (e) click a "Switch to Tab" row in the command bar. Each should do what its name says; tell me any that does not | Nothing | open |

## Switching over (item 2)

When you are ready to try it on your everyday Dia:

```sh
cd ~/Desktop/dia-arc-tweaks
# quit Dia first
bin/arclook apply
bin/arclook on all
```

Then open Dia. Expect: one macOS prompt for the "Dia Safe Storage" password, possibly a prompt allowing Terminal to change apps, and Dia's own "Dia has been modified" notice. To go back at any time: quit Dia, `bin/arclook restore`.

What this first real install will tell us (none of it can be learned on the dev copy, which uses a stand-in keychain): whether your Dia stays signed in, how many prompts there are, and whether Dia's updater still works on the patched copy.
