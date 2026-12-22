#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELECTOR="$SCRIPT_DIR/issue-selector/issue-selector"
CURRENT_BRANCH=$(git branch --show-current)

# Build selector if missing
if [ ! -x "$SELECTOR" ]; then
  echo "Building issue selector..."
  (cd "$SCRIPT_DIR/issue-selector" && go build -o issue-selector .)
fi

echo "Fetching issues..."

ISSUES=$(gh issue list --state open --limit 50 --json number,title --template '{{range .}}{{.number}}{{"\t"}}{{.title}}{{"\n"}}{{end}}' | sort -k1rn)

if [ -z "$ISSUES" ]; then
  echo "No open issues found."
  exit 1
fi

ISSUE_NUMBER=$(echo "$ISSUES" | "$SELECTOR")

if [ -z "$ISSUE_NUMBER" ]; then
  echo "No issue selected."
  exit 1
fi

echo ""
echo "Creating branch for issue #${ISSUE_NUMBER} based on ${CURRENT_BRANCH}..."
gh issue develop "$ISSUE_NUMBER" --base "$CURRENT_BRANCH"
