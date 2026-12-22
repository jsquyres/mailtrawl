#!/bin/bash
# Checks that every commit in BASE..HEAD is signed off by its author, who
# thereby certifies the Developer Certificate of Origin
# (https://developercertificate.org).
#
#   scripts/check-signoffs.sh BASE HEAD
#
# A GitHub bot signs with its name; Dependabot's address there isn't its author's.
set -euo pipefail

if [[ $# -ne 2 ]]; then
    sed -n '2,6s/^# \{0,1\}//p' "$0" >&2
    exit 2
fi
commits=$(git rev-list --reverse "$1..$2")
if [[ -z $commits ]]; then
    echo "There are no commits in $1..$2." >&2
    exit 1
fi

problems=0
for c in $commits; do
    name=$(git log -1 --format=%an "$c")
    email=$(git log -1 --format=%ae "$c")
    wanted="$name <$email>"
    signed=
    while IFS= read -r signer; do
        if [[ $signer == "$wanted" ]]; then signed=yes; fi
        if [[ $email == *'[bot]@users.noreply.github.com' && $signer == "$name <"?*'>' ]]; then signed=yes; fi
    done < <(git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' "$c")
    if [[ -z $signed ]]; then
        git log -1 --format="%h \"%s\": needs \"Signed-off-by: $wanted\"" "$c" >&2
        problems=$((problems + 1))
    fi
done

if ((problems > 0)); then
    echo "The author has to sign off. For your own commits: git rebase --signoff $1" >&2
    echo "See \"Commits\" in AGENTS.md." >&2
    exit 1
fi
