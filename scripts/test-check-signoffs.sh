#!/bin/bash
# Tests check-signoffs.sh, on a throwaway repository.
set -euo pipefail

CHECK="$(cd "$(dirname "$0")" && pwd)/check-signoffs.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/repo"
cd "$TMP/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME='Jo Park' GIT_AUTHOR_EMAIL=jo@example.com
export GIT_COMMITTER_NAME='Jo Park' GIT_COMMITTER_EMAIL=jo@example.com
git init -q -b main --template= .
failures=0

commit() { git commit -q --allow-empty "$@"; }
range() { # good|bad WHAT; then starts over from the first commit
    local got=good
    # A crash isn't "bad": the script has to say what is wrong.
    if ! "$CHECK" base HEAD 2>"$TMP/said"; then
        got=crashed
        if grep -qE 'needs "Signed-off-by: |no commits in' "$TMP/said"; then got=bad; fi
    fi
    if [[ $got != "$1" ]]; then
        echo "FAILED: wanted $1, got $got: $2" >&2
        failures=$((failures + 1))
    fi
    git reset -q --hard base
}

commit -m 'Anything goes before the base'
git tag base
range bad 'an empty range'
commit -s -m 'feat: one'
commit -s -m 'fix: two' -m 'Why it is so.'
range good 'signed by the author'
commit -m 'feat: one'
commit -s -m 'fix: two'
range bad 'one without, under one with'
commit -m 'feat: one' -m 'Signed-off-by: Someone Else <else@example.com>'
range bad 'signed by someone else only'
commit -s -m 'feat: one' -m 'Signed-off-by: Someone Else <else@example.com>'
range good 'signed by the author and someone else'
commit -m 'feat: one' -m 'Signed-off-by: Jo Park <other@example.com>'
range bad 'another address'
commit -m 'feat: one' -m 'Signed-off-by: Jo Park <jo@example.com>' -m 'More text.'
range bad 'not at the end'
export GIT_AUTHOR_NAME='dependabot[bot]' GIT_AUTHOR_EMAIL='1+dependabot[bot]@users.noreply.github.com'
commit -m 'ci: one' -m 'Signed-off-by: dependabot[bot] <support@example.com>'
range good "a bot, whose address isn't its author's"
commit -m 'ci: one'
range bad 'a bot without'
commit -m 'ci: one' -m 'Signed-off-by: dependabot[bot] <>'
range bad 'a bot with an empty address'
GIT_AUTHOR_EMAIL=someone@example.com commit -m 'ci: one' -m 'Signed-off-by: dependabot[bot] <support@example.com>'
range bad 'not a bot, but called one'

if ((failures > 0)); then exit 1; fi
echo "check-signoffs.sh: all tests passed"
