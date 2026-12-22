#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   ./pr-unresolved-comments.sh <pr-number>
#   ./pr-unresolved-comments.sh        # auto-detect from current branch

# --- Resolve PR number ---
if [[ $# -ge 1 ]]; then
  PR_NUMBER="$1"
else
  PR_NUMBER=$(gh pr view --json number -q .number 2>/dev/null || true)
  if [[ -z "${PR_NUMBER:-}" ]]; then
    echo "❌ Could not determine PR number. Provide it explicitly."
    exit 1
  fi
fi

# --- Resolve owner/repo from git remote ---
REMOTE_URL=$(git config --get remote.origin.url)

if [[ "$REMOTE_URL" =~ github.com[:/](.+)/(.+)\.git ]]; then
  OWNER="${BASH_REMATCH[1]}"
  REPO="${BASH_REMATCH[2]}"
else
  echo "❌ Could not parse GitHub owner/repo from remote URL."
  exit 1
fi

echo "🔎 Fetching unresolved review comments for PR #$PR_NUMBER..."
echo

RESULT=$(gh api graphql -f query='
query($owner:String!, $repo:String!, $pr:Int!) {
  repository(owner:$owner, name:$repo) {
    pullRequest(number:$pr) {
      reviewThreads(first:100) {
        nodes {
          isResolved
          comments(first:100) {
            nodes {
              author { login }
              body
              path
              line
              createdAt
              url
            }
          }
        }
      }
    }
  }
}
' -F owner="$OWNER" -F repo="$REPO" -F pr="$PR_NUMBER")

COUNT=$(echo "$RESULT" | jq '
[
  .data.repository.pullRequest.reviewThreads.nodes[]
  | select(.isResolved == false)
  | .comments.nodes[]
] | length
')

if [[ "$COUNT" -eq 0 ]]; then
  echo "✅ No unresolved review comments."
  exit 0
fi

echo "📝 $COUNT unresolved comment(s):"
echo

echo "$RESULT" | jq -r '
.data.repository.pullRequest.reviewThreads.nodes[]
| select(.isResolved == false)
| .comments.nodes[]
| "----------------------------------------\n\(.path):\(.line)\nAuthor: \(.author.login)\nCreated: \(.createdAt)\n\n\(.body)\n\n\(.url)\n"
'
