# Contributing to CommonFind

[Open an issue](https://github.com/ahmedfathy21/CommonFind/issues/new) to report a bug or discuss a feature. Include reproduction steps for bugs and remove private filenames and clipboard contents from examples.

To submit a fix, fork the repository, clone your fork and create a branch from `main`. Push the branch to your fork and open a pull request against `ahmedfathy21/CommonFind:main`. Include the test results and screenshots for visible changes.

## Development

Build from source using the [README](README.md). For quick iteration use `swift run CommonFind`. Quit any installed copy first so the shortcut is free. The app uses SwiftUI and AppKit. Test login behavior with the packaged app in a stable location. Verify quiet startup, opening search from the menu bar, closing the window and summoning it again, then quitting from the menu. SearchCore handles filesystem enumeration and ranking independently of the interface.

Before submitting a change, run `swift run SearchCoreTests` and `./scripts/build-app.sh`. The test executable uses temporary files and works without XCTest. Add regression cases under Tests/SearchCoreTests and call them from main.

For UI changes, try a folder with a nested file, a query matching several item types, keyboard navigation, clearing search and automatic updates after a rename, and invoking the global shortcut from another app. Use sample paths and harmless clipboard text in screenshots.

Keep changes focused. Describe the problem, expected behavior, macOS and Swift versions, and how you tested the fix. Explain any changes to data access, persistence or performance. Good first projects include ranking tests, better empty states and reporting inaccessible folders.

## Launcher keyboard tests

Run `./scripts/test-keyboard.sh` in an active macOS desktop session. The test brings a launcher window forward and routes AppKit key events to it using temporary files. Leave the window focused while it runs. Use `--snapshot` to capture the scrolled selection in `.build/keyboard.png`.

Use `./scripts/test-keyboard.sh --open` to also launch Visual Studio Code, open a temporary text file with its default handler and reveal Visual Studio Code in Finder. These checks require VS Code in Applications and run as separate sessions because each launch transfers foreground control.
