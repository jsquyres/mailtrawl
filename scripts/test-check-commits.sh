#!/bin/bash
# Tests check-commits.sh, on messages and on a throwaway repository.
set -euo pipefail

CHECK="$(cd "$(dirname "$0")" && pwd)/check-commits.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
failures=0

report() { # WANTED GOT WHAT
    if [[ $1 != "$2" ]]; then
        echo "FAILED: wanted $1, got $2: $3" >&2
        failures=$((failures + 1))
    fi
}

message() { # good|bad MESSAGE
    printf '%s\n' "$2" >"$TMP/message"
    local got=good
    "$CHECK" --message "$TMP/message" 2>/dev/null || got=bad
    report "$1" "$got" "$2"
}

message good 'feat: search by sender'
message good 'fix(core)!: read dates as Gregorian'
message good 'chore(main): release 0.2.0'
message good 'ci(deps): bump the actions group with 2 updates'
message good $'fix: keep the selection\n\nThe list was rebuilt from scratch.'
message good $'fix: x\n# a comment git drops\n'
message good $'fix: x\n\n# ------------------------ >8 ------------------------\nGenerated with Claude'
message good 'fixup! feat: search by sender'
message good $'fix: x\n\nCo-authored-by: Claude Martin <claude.martin@example.com>'
message good $'fix: x\n\nReviewed-by: Aideen Fable <aideen@example.com>'
message good $'fix: stop the cursor jumping\n\nMoved by the cursor keys.'
message good $'fix: x\n\nThe selection made with cursor keys was lost.'
message good $'ci: x\n\nCo-authored-by: dependabot[bot] <support@github.com>'

message bad 'Add a feature'
message bad 'feature: search'
message bad 'fix:no space'
message bad 'fix: ends with a period.'
message bad 'Revert "fix: something"'
message bad ''
message bad "fix: $(printf 'x%.0s' {1..70})"
message bad $'fix: x\nno empty line'
message bad $'fix: x\n\nCo-Authored-By: Claude <noreply@anthropic.com>'
message bad $'fix: x\n\nCo-authored-by: Claude Opus 5.6 (1M context) <someone@example.com>'
message bad $'fix: x\n\nAssisted-by: GitHub Copilot'
message bad $'fix: x\n\nAssisted-by: Claude:claude-opus-5 coccinelle'
message bad $'fix: x\n\nCo-authored-by: copilot-swe-agent[bot] <1+Copilot@users.noreply.github.com>'
message bad $'fix: x\n\nCo-authored-by: devin-ai-integration[bot] <2+devin@users.noreply.github.com>'
message bad $'fix: x\n\nCo-authored-by: Google Gemini <gemini@example.com>'
message bad $'fix: x\n\nImplemented with Claude Code.'
message bad $'fix: x\n\nWritten by an AI assistant, mostly.'
message bad $'fix: x\n\nCo-authored-by: Someone <bot@openai.com>'
message bad $'fix: x\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)'
message bad $'fix: x\n\nClaude-Session: https://claude.ai/code/session_1'

cd "$TMP"
git init -q -b main --template= repo
cd repo
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=Someone GIT_AUTHOR_EMAIL=someone@example.com
export GIT_COMMITTER_NAME=Someone GIT_COMMITTER_EMAIL=someone@example.com
commit() { git commit -q --allow-empty -m "$1"; }
range() { # good|bad WHAT; then starts over from the first commit
    local got=good
    "$CHECK" base HEAD 2>/dev/null || got=bad
    report "$1" "$got" "$2"
    git reset -q --hard base
}

commit 'Anything goes before the base'
git tag base
range bad 'an empty range'
commit 'feat: one'
commit 'fix: two'
range good 'two good commits'
commit 'No type'
commit 'fix: two'
range bad 'a bad commit under a good one'
commit 'feat: one'
commit 'fixup! feat: one'
range bad 'a fixup'
GIT_AUTHOR_NAME=Claude commit 'feat: one'
range bad 'an AI author'
GIT_AUTHOR_NAME='copilot-swe-agent[bot]' commit 'feat: one'
range bad 'an AI bot as author'
GIT_AUTHOR_NAME='dependabot[bot]' commit 'ci(deps): one'
range good 'another bot as author'
GIT_COMMITTER_EMAIL=noreply@anthropic.com commit 'feat: one'
range bad 'an AI committer'
git checkout -q -b side
commit 'feat: side'
git checkout -q main
commit 'feat: one'
git merge -q --no-ff -m 'chore: merge side' side
range bad 'a merge'

if ((failures > 0)); then exit 1; fi
echo "check-commits.sh: all tests passed"
