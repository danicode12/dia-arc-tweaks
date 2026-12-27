# Safety rules

Priorities, in order: security, safety, reliability, then looks.

These are the starting rules. The research reports may tighten them.

## Every tweak

1. Off by default.
2. Appearance and window behaviour only. A tweak never reads page content, tabs, history, cookies or passwords.
3. No network access.
4. If the part of Dia a tweak expects is missing or different, the tweak turns itself off. It never crashes Dia.
5. One tweak, one folder, one switch. Small enough to review in one sitting.

## The loader

1. Built from source on the user's Mac. No downloaded binaries.
2. Nothing fetched from the network runs without verification.
3. The original Dia is kept untouched, and one command puts it back.
4. Browser security updates are never delayed by us.
5. The security tradeoffs are written down plainly in the README.
