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

Use `./scripts/test-keyboard.sh --open` to also launch Visual Studio Code, open a temporary text file with its default handler, reveal Visual Studio Code in Finder, and open temporary folders with Return and keypad Enter. Use `--folder` or `--folder-keypad` for either folder check alone. Only the full suite requires VS Code in Applications. Launch checks run in separate sessions because each launch transfers foreground control.

## Measuring search performance

Run both commands on the same Mac in release mode with other heavy workloads paused.

```sh
swift run -c release SearchBenchmarks
swift run -c release SearchBenchmarks --mixed
```

The first command measures eight queries against deterministic collections of 10,000, 100,000 and 250,000 synthetic filenames. The mixed workload adds multiple scripts and extensions, path fragments, 200 simulated content hits and 200 usage weights. Each result reports the median of three calls to `Search.matches` and checks that ordered IDs stay consistent. The timer covers in-memory matching and ranking only. Catalog construction, SQLite queries, typing delay and rendering are outside the measurement. Record the query, size, build and hardware when reporting regressions.

The matcher still visits each entry. Precomputed character masks and path fingerprints can reject impossible candidates cheaply. A possible match must pass the full comparison before being returned. When changing these filters, test for missed hits as well as changes in ordering, including Unicode, one-edit typos, abbreviations, captions and late favorites.
