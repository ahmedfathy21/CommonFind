# CommonFind development plan

1. Build a local filename index for applications and selected folders. Rank all matches together and support multiple words and nested paths.
2. Build a Mac window inspired by Linux file managers. Include Places, folder navigation, a shared search field, keyboard selection, opening and revealing items, and optional clipboard text.
3. Test ranking and indexing against temporary directories, build a launchable app, and document installation, privacy and contribution steps.
4. Implemented in 0.2.0 — a configurable global shortcut and automatic updates by search root.
5. Implemented in 0.3.0 — menu bar operation and optional launch at login.
6. Implemented in 0.4.0 — fuzzy name matching and an optional Quick Look pane.
7. Next, measure large indexes, evaluate per-directory updates and prepare signed releases. Decide which document formats need deeper search before adding parsers.

The first release is ready to try when a single query can show multiple kinds together, browsing works without a query, and closing the app discards the index.
