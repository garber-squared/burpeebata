#!/usr/bin/env bash
#
# branch-realign-interactive.sh
#
# Uses Claude to analyze the current branch's PR, determine which files are
# intentional vs noise from merge history, and dry-run the realign script.
#
# Automatically detects the feature branch (current branch) and base branch
# (PR target) using `gh pr view`.
#
# Usage:
#   ./scripts/branch-realign-interactive.sh
#
# Can also override auto-detection:
#   ./scripts/branch-realign-interactive.sh <feature-branch> <base-branch>

set -euo pipefail
unset ANTHROPIC_API_KEY

if ! command -v claude &>/dev/null; then
    echo "Error: 'claude' CLI is not installed or not in PATH."
    echo "Install it from: https://docs.anthropic.com/en/docs/claude-code/overview"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ $# -ge 2 ]]; then
    FEATURE_BRANCH="$1"
    BASE_BRANCH="$2"
else
    FEATURE_BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null)
    if [[ -z "$FEATURE_BRANCH" ]]; then
        echo "Error: Could not determine current branch."
        exit 1
    fi

    echo "Detecting PR for branch: $FEATURE_BRANCH ..."
    PR_INFO=$(gh pr view "$FEATURE_BRANCH" --json baseRefName,headRefName,number,title 2>/dev/null || true)

    if [[ -z "$PR_INFO" ]]; then
        echo "Error: No open PR found for branch '$FEATURE_BRANCH'."
        echo "Usage: $0 <feature-branch> <base-branch>"
        exit 1
    fi

    BASE_BRANCH=$(echo "$PR_INFO" | jq -r '.baseRefName')
    PR_NUMBER=$(echo "$PR_INFO" | jq -r '.number')
    PR_TITLE=$(echo "$PR_INFO" | jq -r '.title')

    echo "Found PR #$PR_NUMBER: $PR_TITLE"
    echo "  Feature: $FEATURE_BRANCH"
    echo "  Base:    $BASE_BRANCH"
    echo ""
fi

claude -p "You are analyzing a git branch to prepare for a realignment (squash onto base).

Feature branch: $FEATURE_BRANCH
Base branch: $BASE_BRANCH

Steps:
1. Run: git fetch origin $FEATURE_BRANCH $BASE_BRANCH --quiet
2. Run: git diff --stat origin/$BASE_BRANCH origin/$FEATURE_BRANCH
3. Run: git log --oneline --no-merges origin/$BASE_BRANCH..origin/$FEATURE_BRANCH
4. If there is an open PR, run: gh pr view --head $FEATURE_BRANCH --json title,body,number --jq '{number,title,body}'

Analyze the diff and commit history. Identify:
- Which files are actual feature work (related to the PR title/purpose)
- Which files are noise from merge history (unrelated changes, deletions of files that exist on the base branch, etc.)

Then run the branch-realign.sh script as a dry run with the appropriate --exclude or --only flags to filter out the noise files. Use the command:
  $SCRIPT_DIR/branch-realign.sh $FEATURE_BRANCH $BASE_BRANCH --dry-run [--exclude or --only flags]

Print your analysis and the dry-run output. End with the exact command the user should run (without --dry-run) to execute the realignment for real."
