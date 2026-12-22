# Contributing to CommonFind

[Open an issue](https://github.com/ahmedfathy21/CommonFind/issues/new) to report a bug or discuss a feature. Include reproduction steps for bugs and remove private filenames and clipboard contents from examples.

To submit a fix, fork the repository, clone your fork and create a branch from `main`. Push the branch to your fork and open a pull request against `ahmedfathy21/CommonFind:main`. Include the test results and screenshots for visible changes.

## Development

Build from source using the [README](README.md). For quick iteration use `swift run CommonFind`. Quit any installed copy first so the shortcut is free. The app uses SwiftUI and AppKit. Test login behavior with the packaged app in a stable location. Verify quiet startup, opening search from the menu bar, closing the window and summoning it again, then quitting from the menu. SearchCore handles filesystem enumeration and ranking independently of the interface.

Before submitting a change, run `swift run SearchCoreTests` and `./scripts/build-app.sh`. The test executable uses temporary files and works without XCTest. Add regression cases under Tests/SearchCoreTests and call them from main.

For UI changes, try a folder with a nested file, a query matching several item types, keyboard navigation, clearing search and automatic updates after a rename, and invoking the global shortcut from another app. Use sample paths and harmless clipboard text in screenshots.

Keep changes focused. Describe the problem, expected behavior, macOS and Swift versions, and how you tested the fix. Explain any changes to data access, persistence or performance. Good first projects include ranking tests, better empty states and reporting inaccessible folders.
