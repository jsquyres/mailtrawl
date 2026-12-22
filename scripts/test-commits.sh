#!/bin/bash
# Builds and tests every commit in BASE..HEAD, oldest first, so that each one
# stands by itself and `git bisect` can be trusted. Compiler warnings count
# as failures.
#
#   scripts/test-commits.sh BASE [HEAD]
#
# Works in a temporary worktree: yours is left alone, and what isn't committed
# isn't tested. A commit with the same code as the one before isn't repeated.
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    sed -n '2,9s/^# \{0,1\}//p' "$0" >&2
    exit 2
fi
cd "$(git rev-parse --show-toplevel)"
commits=$(git rev-list --reverse "$1..${2:-HEAD}")
if [[ -z $commits ]]; then
    echo "There are no commits in $1..${2:-HEAD}." >&2
    exit 1
fi

TESTS=$PWD/scripts/run-tests.sh # older commits may lack it
TMP=$(mktemp -d)
trap 'git worktree remove --force "$TMP/tree" 2>/dev/null || true; rm -rf "$TMP"' EXIT
git worktree add -q --detach "$TMP/tree" "$1"

tested=
for c in $commits; do
    echo "=== $(git log -1 --format='%h %s' "$c")"
    git -C "$TMP/tree" checkout -q --detach "$c"
    code=$(git ls-tree "$c" Package.swift Package.resolved Sources Tests)
    if [[ $code == "$tested" ]]; then
        echo "The code is the same as in the commit before."
        continue
    fi
    if ! (cd "$TMP/tree" && "$TESTS"); then
        echo "FAILED at $(git log -1 --format='%h %s' "$c")" >&2
        exit 1
    fi
    tested=$code
done
