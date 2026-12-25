#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --target SearchCore
bin="$(swift build --show-bin-path)"
objects=("$bin/SearchCore.o")
if [[ ! -f "${objects[0]}" ]]; then
    objects=("$bin"/SearchCore.build/*.swift.o)
fi
swiftc -DKEYBOARD_TESTS -I "$bin" -I "$bin/Modules" "${objects[@]}" \
    Sources/CommonFind/*.swift Tests/LauncherTests/Keyboard.swift -o .build/KeyboardTests
# Each external launch hands foreground control to a different process.
# Start the next check in a fresh foreground session.
.build/KeyboardTests "$@"
if [[ "${1:-}" == "--open" ]]; then
    sleep 2
    .build/KeyboardTests --file
    sleep 2
    .build/KeyboardTests --finder
    sleep 2
    .build/KeyboardTests --folder
    sleep 2
    .build/KeyboardTests --folder-keypad
fi
