#!/bin/bash
# Applies this repository's GitHub settings and the rules in .github/rulesets.
# Safe to run again after changing them. Needs `jq`, and `gh` signed in as an
# admin.
#
#   scripts/setup-github.sh [OWNER/REPO]
#
# Run it after main exists: from then on, nothing reaches main except through
# a pull request that passes CI, for anyone.
set -euo pipefail

command -v jq >/dev/null || { echo "Install jq first (brew install jq)." >&2; exit 1; }
cd "$(dirname "$0")/.."
REPO=${1:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}

put() { # PATH, with the JSON body on standard input
    gh api --silent -X PUT "repos/$REPO/$1" --input -
}

echo "Settings of $REPO"
# Only rebase merges, which keep each commit of a pull request as it is.
gh api --silent -X PATCH "repos/$REPO" --input - <<'JSON'
{
  "allow_rebase_merge": true,
  "allow_squash_merge": false,
  "allow_merge_commit": false,
  "allow_auto_merge": true,
  "allow_update_branch": false,
  "delete_branch_on_merge": true,
  "web_commit_signoff_required": true,
  "security_and_analysis": {
    "secret_scanning": { "status": "enabled" },
    "secret_scanning_push_protection": { "status": "enabled" }
  }
}
JSON
echo "Workflows: read-only by default, with pinned actions"
put actions/permissions <<<'{"enabled": true, "allowed_actions": "selected", "sha_pinning_required": true}'
put actions/permissions/selected-actions <<<'{"github_owned_allowed": true, "verified_allowed": false, "patterns_allowed": ["googleapis/release-please-action@*"]}'
put actions/permissions/workflow <<<'{"default_workflow_permissions": "read", "can_approve_pull_request_reviews": false}'
echo "Alerts, private vulnerability reports, and releases that can't be changed"
for feature in vulnerability-alerts private-vulnerability-reporting immutable-releases; do
    gh api --silent -X PUT "repos/$REPO/$feature"
done

for file in .github/rulesets/*.json; do
    name=$(jq -r .name "$file")
    id=$(gh api "repos/$REPO/rulesets" | jq -r --arg name "$name" '.[] | select(.name == $name) | .id')
    echo "Ruleset \"$name\""
    if [[ -n $id ]]; then
        put "rulesets/$id" <"$file"
    else
        gh api --silent -X POST "repos/$REPO/rulesets" --input "$file"
    fi
done
