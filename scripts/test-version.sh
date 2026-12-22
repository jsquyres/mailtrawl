#!/bin/bash
# Tests version.sh, in a throwaway repository.
set -euo pipefail

cd "$(dirname "$0")"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/scripts"
cp version.sh "$TMP/scripts/"
cd "$TMP"
echo 1.2.3 >version.txt
unset RELEASE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
# Look for no repository above this one.
export GIT_CEILING_DIRECTORIES="${TMP%/*}"
failures=0

expect() { # WANTED WHAT
    local got
    got=$(scripts/version.sh)
    if [[ "$got" != "$1" ]]; then
        echo "FAILED: wanted '$1', got '$got': $2" >&2
        failures=$((failures + 1))
    fi
}

expect '1.2.3-dev' 'no repository'
git init -q --template= .
git add .
git -c user.name=Test -c user.email=test@example.com commit -q -m 'feat: one'
commit=$(git rev-parse --short HEAD)
expect "1.2.3-dev ($commit)" 'as committed'
touch new
expect "1.2.3-dev ($commit, modified)" 'a new file'
git config status.showUntrackedFiles no
expect "1.2.3-dev ($commit, modified)" 'a new file that git was told not to mention'
rm new
echo '# more' >>scripts/version.sh
expect "1.2.3-dev ($commit, modified)" 'a changed file'
RELEASE=1 expect '1.2.3' 'a release'

if ((failures)); then exit 1; fi
echo "version.sh: all tests passed"
