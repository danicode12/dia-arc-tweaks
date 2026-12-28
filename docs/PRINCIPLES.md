# Safety rules

Priorities, in order: security, safety, reliability, then looks.

## Every tweak

1. Off by default.
2. Appearance and window behaviour only. A tweak never reads page content, history, cookies or passwords, and never touches Dia's networking, updater, sign-in or self-check. Five narrow exceptions, each stated in the tweak's header: `sidebarAddress` reads the address Dia itself shows in its toolbar, to show it in the sidebar; `newTabCommandBar` takes the one address Dia is about to load from the command bar and hands it back to Dia to open in a new tab; `sidebarMetrics` checks whether a sidebar label's text is exactly "New", to show "New Tab", and measures the width of tab titles (`sidebarFolders` does the same for group names); `plainCommandBar` takes the styled text of each command bar suggestion and sets it again with larger fonts. `commandBarOpenTabs` reads the titles and icons of the tabs shown in the sidebar and the title of each command bar suggestion, to offer "Switch to Tab". None of them stores, logs or sends what it reads.
3. No network access.
4. It lists every Dia class and method it depends on, with the method's exact signature. If any is missing or changed, the core does not install the tweak.
5. If something it expects at run time is not there, it falls back to Dia's own behaviour. It never crashes Dia.
6. It keeps Dia's own views in Dia's layout: fade or move, never remove.
7. One tweak, one folder, one switch. Small enough to review in one sitting. The file's header comment says what it touches.
8. No machine-code patching, no writing to Swift objects' internals.

## The loader

1. Built from source on the user's Mac. No downloaded binaries, no network code.
2. No signing key or certificate is ever created.
3. The patched Dia keeps the hardened runtime and loads only macOS, the vendor's code and one exact add-on build.
4. The genuine Dia is kept, re-verified on every use, and one command puts it back byte for byte.
5. Dia's own updater is never switched off.
6. Never runs as root.
7. The security tradeoffs are written down plainly in the README.

## Development

1. Development and tests run only on copies of Dia under `build/`, each with its own home folder and a mock keychain. Never on `/Applications/Dia.app` or the real profile.
2. We do not bypass Dia's sign-in, hide from its self-check, or alter what it reports to its vendor.
3. DiaTweaks is studied, not copied: it has no licence.
