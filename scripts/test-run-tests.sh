#!/bin/bash
# Tests run-tests.sh, with a stand-in for swift.
set -euo pipefail

RUN="$(cd "$(dirname "$0")" && pwd)/run-tests.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/swift" <<'SWIFT'
#!/bin/bash
printf '%b\n' "$OUTPUT"
exit "$STATUS"
SWIFT
chmod +x "$TMP/swift"
failures=0

run() { # good|bad STATUS OUTPUT
    local got=good
    PATH="$TMP:$PATH" STATUS=$2 OUTPUT=$3 "$RUN" >/dev/null 2>&1 || got=bad
    if [[ $got != "$1" ]]; then
        echo "FAILED: wanted $1, got $got: $3" >&2
        failures=$((failures + 1))
    fi
}

run good 0 'Build complete!\nTest run with 3 tests passed'
run bad 1 'Test run with 3 tests failed'
run bad 0 '/x/Sources/A.swift:4:16: warning: never used\nTest run with 3 tests passed'
run bad 0 '/x/Tests/A.swift:4:16: \033[1;33mwarning: \033[1;39mnever used\033[0;0m'
run bad 0 '\033[1mmacro expansion #expect:1:22: \033[1;33mwarning: \033[1;39mno async operations occur\033[0;0m'
run bad 0 '<unknown>:0: warning: no such module'
run bad 0 'warning: conditional compilation flags do not have values in Swift'
run bad 0 '\xff\xfe\n/x/Sources/A.swift:4:16: warning: never used'
run bad 0 '/x/Package.swift: A-product: ld: warning: ignoring duplicate libraries'
run good 0 "/x/Package.swift: A-product: ld: warning: search path '/Library/Developer/CommandLineTools/Developer/usr/lib' not found"
run good 0 'Test "a warning: is shown" passed'

if ((failures > 0)); then exit 1; fi
echo "run-tests.sh: all tests passed"
