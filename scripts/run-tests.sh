#!/bin/bash
# Runs `swift test` on the package in the current folder, and fails as well if
# the compiler warned about anything in it.
#
#   scripts/run-tests.sh
#
# Swift's own -warnings-as-errors isn't enough: in Swift 5 mode it lets
# warnings about actor isolation through. Files that needn't be compiled again
# repeat no warnings; `swift package clean` first shows them all.
set -euo pipefail

LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT
swift test 2>&1 | tee "$LOG"

# Any warning counts, wherever it says it is: one inside #expect names no file.
# The exception is a bug in Swift 6.4 without Xcode, which has the linker look
# in folders that don't exist. The C locale copes with bytes that aren't UTF-8.
export LC_ALL=C
BUG="ld: warning: search path '/Library/Developer/CommandLineTools/Developer/"
warnings=$(sed $'s/\033\\[[0-9;]*m//g' "$LOG" | awk -v bug="$BUG" '/(^|: )warning: / && !index($0, bug)' | sort -u)
if [[ -n $warnings ]]; then
    printf '\nFAILED: the compiler warned:\n%s\n' "$warnings" >&2
    exit 1
fi
