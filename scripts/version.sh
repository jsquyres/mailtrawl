#!/bin/bash
# Prints the version of the code here, as the app shows it.
#
#   0.1.0                      with RELEASE=1, which only the release workflow
#                              and its rehearsal in CI set
#   0.1.0-dev (a2d0c94)        otherwise: the last release, and the commit
#   0.1.0-dev (a2d0c94, modified)   with changes that aren't committed
set -euo pipefail

cd "$(dirname "$0")/.."
version=$(cat version.txt)
if [[ "${RELEASE:-}" == 1 ]]; then
    echo "$version"
elif commit=$(git rev-parse --short HEAD 2>/dev/null); then
    changes=$(git status --porcelain --untracked-files=normal)
    echo "$version-dev ($commit${changes:+, modified})"
else
    # Not a checkout, but a copy of the files.
    echo "$version-dev"
fi
