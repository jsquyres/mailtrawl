#!/bin/bash
# Checks commit messages against the rules in AGENTS.md: Conventional Commits,
# no leftover fixups, no merges, and no credit to AI tools.
#
#   scripts/check-commits.sh BASE HEAD       every commit in BASE..HEAD
#   scripts/check-commits.sh --message FILE  one message, as a commit-msg hook
#
# As a hook it lets fixup! and squash! commits through, since those are how
# you prepare a rebase; in a pull request they are errors.
set -euo pipefail

TYPES='build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test'
SUBJECT="^($TYPES)(\([a-z0-9._/-]+\))?!?: [^ .](.*[^ .])?$"
MAX=72

TOOL='((github |google |openai |anthropic )?(claude|chatgpt|gpt|codex|copilot|gemini|cursor|devin|windsurf|aider|llm|ai))'
BOT='(claude|chatgpt|codex|copilot|gemini|cursor|devin|windsurf|aider)[a-z0-9-]*\[bot\]'
MAKER='@([a-z0-9-]+\.)*(anthropic|openai|cursor|cognition|codeium|windsurf)\.(com|ai|sh)'
# A tool's name by itself or with a model name or version after it, but not a
# person who shares it ("Claude Martin").
# The Linux kernel's form, "Claude:claude-opus-5", is one too.
CREDIT="^[a-z-]+-(by|with): *$TOOL(:.*|([ -](code|agent|assistant|cli|opus|sonnet|haiku|fable|pro|flash|[0-9][^ <]*|\([^)]*\)))* *(<.*)?)$"
# Not "made with cursor keys": the sentence ends there, or names a product.
MADE="(assisted|authored|built|coded|created|developed|drafted|generated|implemented|made|produced|written) (with|by|using) (an? |the )?\[?$TOOL([ -](code|agent|assistant|cli|opus|sonnet|haiku|fable)[^a-z]*|[]).,;:!]|$)"
SESSION='^claude-[a-z-]+:|https://claude\.ai/code'

problems=0

complain() { # LABEL PROBLEM
    echo "$1: $2" >&2
    problems=$((problems + 1))
}

has() { # PATTERN TEXT
    grep -qiE -- "$1" <<<"$2"
}

check() { # LABEL MESSAGE
    local label=$1 subject second
    subject=$(sed -n 1p <<<"$2")
    second=$(sed -n 2p <<<"$2")
    if ! [[ $subject =~ $SUBJECT ]]; then
        complain "$label" "the subject must look like \"fix(core): describe the change\", with no final period (types: ${TYPES//|/, })"
    fi
    if ((${#subject} > MAX)); then complain "$label" "the subject is ${#subject} characters long; the limit is $MAX"; fi
    if [[ -n $second ]]; then complain "$label" "leave the line after the subject empty"; fi
    if has "$CREDIT" "$2" || has "^[a-z-]+-(by|with):.*($MAKER|$BOT)" "$2" || has "$MADE" "$2" || has "$SESSION" "$2" || [[ $2 == *🤖* ]]; then
        complain "$label" "remove the credit to an AI tool"
    fi
}

if [[ ${1:-} == --message && $# -eq 2 ]]; then
    # What git itself drops: everything from the scissors line on, and comments.
    message=$(sed -e '/^# -* >8 -*$/,$d' -e '/^#/d' "$2")
    if [[ $message =~ ^(fixup|squash|amend)!\  ]]; then exit 0; fi
    check "commit message" "$message"
elif [[ $# -eq 2 ]]; then
    commits=$(git rev-list --reverse "$1..$2")
    if [[ -z $commits ]]; then
        echo "There are no commits in $1..$2." >&2
        exit 1
    fi
    for c in $commits; do
        label=$(git log -1 --format='%h "%s"' "$c")
        if [[ $(git rev-list --no-walk --count --merges "$c") != 0 ]]; then
            complain "$label" "rebase onto the base branch instead of merging it"
            continue
        fi
        message=$(git log -1 --format=%B "$c")
        if [[ $message =~ ^(fixup|squash|amend)!\  ]]; then
            complain "$label" "squash this into the commit it fixes (git rebase -i --autosquash)"
            continue
        fi
        check "$label" "$message"
        who=$(git log -1 --format='authored-by: %an <%ae>%ncommitted-by: %cn <%ce>' "$c")
        if has "$CREDIT" "$who" || has "$MAKER|$BOT" "$who"; then
            complain "$label" "the author or committer is an AI tool"
        fi
    done
else
    sed -n '2,9s/^# \{0,1\}//p' "$0" >&2
    exit 2
fi

if ((problems > 0)); then
    echo "See \"Commits\" in AGENTS.md." >&2
    exit 1
fi
