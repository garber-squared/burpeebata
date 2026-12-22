#!/bin/bash

# Review a GitHub PR against its linked issue requirements
# Usage: ./pr-review.sh [ISSUE_NUMBER] [PR_NUMBER]
# If no numbers provided, extracts issue from branch name and detects open PR

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
OUTPUT_DIR="docs"

# Parse arguments
ISSUE_NUMBER="$1"
PR_NUMBER="$2"

# Show help
if [[ "$1" == "-h" ]] || [[ "$1" == "--help" ]]; then
    echo "Usage: $0 [ISSUE_NUMBER] [PR_NUMBER]"
    echo ""
    echo "Reviews a GitHub PR against its linked issue requirements"
    echo ""
    echo "Arguments:"
    echo "  ISSUE_NUMBER    The issue number to review against (optional if branch name is prefixed)"
    echo "  PR_NUMBER       The PR number to review (optional, auto-detected from current branch)"
    echo ""
    echo "Output:"
    echo "  Saves review to docs/ISSUE_<NUMBER>_REVIEW.md"
    echo "  Posts a comment on the PR with Approved or Not Approved verdict"
    exit 0
fi

# Check prerequisites
if ! command -v gh &> /dev/null; then
    echo -e "${RED}❌ Error: GitHub CLI (gh) is not installed${NC}"
    echo "Install it from: https://cli.github.com/"
    exit 1
fi

if ! gh auth status &> /dev/null; then
    echo -e "${RED}❌ Error: Not authenticated with GitHub CLI${NC}"
    echo "Run: gh auth login"
    exit 1
fi

if ! git rev-parse --git-dir &> /dev/null; then
    echo -e "${RED}❌ Error: Not in a git repository${NC}"
    exit 1
fi

if ! command -v jq &> /dev/null; then
    echo -e "${RED}❌ Error: jq is not installed${NC}"
    exit 1
fi

# If no issue number provided, try to extract from branch name
if [[ -z "$ISSUE_NUMBER" ]]; then
    CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
    if [[ "$CURRENT_BRANCH" =~ ^([0-9]+)- ]]; then
        ISSUE_NUMBER="${BASH_REMATCH[1]}"
        echo -e "${YELLOW}ℹ️  No issue number provided, using #${ISSUE_NUMBER} from branch '${CURRENT_BRANCH}'${NC}"
    else
        echo -e "${RED}❌ Error: Issue number is required${NC}"
        echo "Usage: $0 <ISSUE_NUMBER> [PR_NUMBER]"
        exit 1
    fi
fi

if ! [[ "$ISSUE_NUMBER" =~ ^[0-9]+$ ]]; then
    echo -e "${RED}❌ Error: Issue number must be a positive integer${NC}"
    exit 1
fi

# Auto-detect PR if not provided
if [[ -z "$PR_NUMBER" ]]; then
    PR_NUMBER=$(gh pr view --json number -q '.number' 2>/dev/null || echo "")
    if [[ -z "$PR_NUMBER" ]]; then
        echo -e "${RED}❌ Error: No open PR found for the current branch${NC}"
        echo "Create a PR first or provide a PR number: $0 $ISSUE_NUMBER <PR_NUMBER>"
        exit 1
    fi
    echo -e "${YELLOW}ℹ️  Auto-detected PR #${PR_NUMBER}${NC}"
fi

REVIEW_FILE="${OUTPUT_DIR}/ISSUE_${ISSUE_NUMBER}_REVIEW.md"
ISSUE_FILE="${OUTPUT_DIR}/ISSUE_${ISSUE_NUMBER}.md"
PR_REVIEW_FILE="${OUTPUT_DIR}/PR_REVIEW_${PR_NUMBER}.md"

# Fetch issue details
echo -e "${BLUE}🔍 Fetching issue #${ISSUE_NUMBER}...${NC}"
ISSUE_JSON=$(gh issue view "$ISSUE_NUMBER" --json number,title,body,state,author,labels,url 2>/dev/null) || {
    echo -e "${RED}❌ Error: Could not fetch issue #${ISSUE_NUMBER}${NC}"
    exit 1
}

ISSUE_TITLE=$(echo "$ISSUE_JSON" | jq -r '.title')
ISSUE_BODY=$(echo "$ISSUE_JSON" | jq -r '.body // "_No description provided_"')
ISSUE_URL=$(echo "$ISSUE_JSON" | jq -r '.url')
echo -e "${GREEN}   ✓ Found: ${ISSUE_TITLE}${NC}"

# Save issue file if it doesn't exist
mkdir -p "$OUTPUT_DIR"
if [[ ! -f "$ISSUE_FILE" ]]; then
    echo -e "${YELLOW}   Saving issue to ${ISSUE_FILE}...${NC}"
    {
        echo "# Issue #${ISSUE_NUMBER}: ${ISSUE_TITLE}"
        echo ""
        echo "**URL:** ${ISSUE_URL}"
        echo ""
        echo "## Description"
        echo ""
        echo "$ISSUE_BODY"
    } > "$ISSUE_FILE"
fi

# Fetch PR details
echo -e "${BLUE}🔍 Fetching PR #${PR_NUMBER}...${NC}"
PR_JSON=$(gh pr view "$PR_NUMBER" --json number,title,body,baseRefName,headRefName,url,author 2>/dev/null) || {
    echo -e "${RED}❌ Error: Could not fetch PR #${PR_NUMBER}${NC}"
    exit 1
}

PR_TITLE=$(echo "$PR_JSON" | jq -r '.title')
PR_BODY=$(echo "$PR_JSON" | jq -r '.body // "_No description provided_"')
PR_BASE=$(echo "$PR_JSON" | jq -r '.baseRefName')
PR_HEAD=$(echo "$PR_JSON" | jq -r '.headRefName')
PR_URL=$(echo "$PR_JSON" | jq -r '.url')
PR_AUTHOR=$(echo "$PR_JSON" | jq -r '.author.login')
echo -e "${GREEN}   ✓ Found: ${PR_TITLE} (${PR_HEAD} -> ${PR_BASE})${NC}"

# Get git diff
echo -e "${BLUE}📊 Computing diff (${PR_BASE}...${PR_HEAD})...${NC}"
GIT_DIFF=$(git diff "origin/${PR_BASE}...HEAD" --stat 2>/dev/null || git diff "${PR_BASE}...HEAD" --stat 2>/dev/null || echo "Could not compute diff")
GIT_DIFF_FULL=$(git diff "origin/${PR_BASE}...HEAD" -- '*.dart' '*.yaml' '*.json' 2>/dev/null | head -1000 || echo "")
CHANGED_FILES=$(git diff "origin/${PR_BASE}...HEAD" --name-only 2>/dev/null || echo "")
echo -e "${GREEN}   ✓ Diff computed${NC}"

# Fetch PR comments for additional context
echo -e "${YELLOW}   Fetching PR comments...${NC}"
PR_COMMENTS=$(gh api "repos/{owner}/{repo}/pulls/${PR_NUMBER}/comments" --paginate 2>/dev/null | jq -r '.[] | "**\(.user.login):** \(.body)"' | head -50 || echo "")
PR_ISSUE_COMMENTS=$(gh api "repos/{owner}/{repo}/issues/${PR_NUMBER}/comments" --paginate 2>/dev/null | jq -r '.[] | "**\(.user.login):** \(.body)"' | head -50 || echo "")

# Write review file for Claude to analyze
echo -e "${YELLOW}   Writing review context to ${REVIEW_FILE}...${NC}"
{
    echo "# PR Review: #${PR_NUMBER} vs Issue #${ISSUE_NUMBER}"
    echo ""
    echo "**PR URL:** ${PR_URL}"
    echo "**Issue URL:** ${ISSUE_URL}"
    echo "**Reviewed:** $(date '+%Y-%m-%d %H:%M:%S')"
    echo ""
    echo "---"
    echo ""
    echo "## Issue #${ISSUE_NUMBER}: ${ISSUE_TITLE}"
    echo ""
    echo "$ISSUE_BODY"
    echo ""
    echo "---"
    echo ""
    echo "## PR #${PR_NUMBER}: ${PR_TITLE}"
    echo ""
    echo "**Author:** ${PR_AUTHOR}"
    echo "**Branch:** \`${PR_HEAD}\` -> \`${PR_BASE}\`"
    echo ""
    echo "### PR Description"
    echo ""
    echo "$PR_BODY"
    echo ""
    echo "---"
    echo ""
    echo "## Changed Files"
    echo ""
    echo '```'
    echo "$GIT_DIFF"
    echo '```'
    echo ""
    echo "### File List"
    echo ""
    echo "$CHANGED_FILES" | sed 's/^/- /'
    echo ""

    if [[ -n "$GIT_DIFF_FULL" ]]; then
        echo "---"
        echo ""
        echo "## Code Diff (first 1000 lines)"
        echo ""
        echo '```diff'
        echo "$GIT_DIFF_FULL"
        echo '```'
        echo ""
    fi

    if [[ -n "$PR_COMMENTS" ]] || [[ -n "$PR_ISSUE_COMMENTS" ]]; then
        echo "---"
        echo ""
        echo "## PR Discussion"
        echo ""
        echo "$PR_ISSUE_COMMENTS"
        echo "$PR_COMMENTS"
        echo ""
    fi

    echo "---"
    echo ""
    echo "## Review Instructions for Claude"
    echo ""
    echo "Carefully review the PR changes against the issue requirements above."
    echo ""
    echo "1. List each requirement from the issue"
    echo "2. For each requirement, state whether it is: ✅ Satisfied, ❌ Not Satisfied, or ⚠️ Partially Satisfied"
    echo "3. Note any regressions, missing edge cases, or quality concerns"
    echo "4. Give a final verdict: **APPROVED** or **NOT APPROVED**"
    echo "5. Write a concise review (markdown) with the verdict and reasoning"
    echo "6. Submit a formal GitHub review on the PR:"
    echo "   - If APPROVED:     gh pr review ${PR_NUMBER} --approve --body '<review>'"
    echo "   - If NOT APPROVED: gh pr review ${PR_NUMBER} --request-changes --body '<review>'"

} > "$REVIEW_FILE"

echo -e "${GREEN}✅ Review context saved to ${REVIEW_FILE}${NC}"
echo ""
echo -e "${BLUE}📋 Summary:${NC}"
echo "   Issue: #${ISSUE_NUMBER} - ${ISSUE_TITLE}"
echo "   PR:    #${PR_NUMBER} - ${PR_TITLE}"
echo "   Base:  ${PR_BASE}"
echo "   Output: ${REVIEW_FILE}"

# Add reviewer
echo ""
echo -e "${BLUE}👤 Adding reviewer @clockworkpc...${NC}"
gh pr edit "$PR_NUMBER" --add-reviewer clockworkpc 2>/dev/null && \
    echo -e "${GREEN}   ✓ Reviewer added${NC}" || \
    echo -e "${YELLOW}   ⚠️  Could not add reviewer (may already be added)${NC}"

# Launch Claude to perform the review
echo ""
echo -e "${BLUE}🤖 Launching Claude to review PR...${NC}"
exec env -u ANTHROPIC_API_KEY claude "
Read ${REVIEW_FILE} which contains the issue requirements and the PR diff.

Your task:
1. Analyze each requirement from the issue
2. Check the changed files and diff to verify each requirement is implemented
3. Write a detailed review with per-requirement status (Satisfied / Not Satisfied / Partial)
4. Give a final verdict: APPROVED or NOT APPROVED
5. Save your review to ${PR_REVIEW_FILE}
6. Submit a formal GitHub review on PR #${PR_NUMBER} using the gh CLI:
   - If APPROVED:       gh pr review ${PR_NUMBER} --approve --body '<your markdown review>'
   - If NOT APPROVED:   gh pr review ${PR_NUMBER} --request-changes --body '<your markdown review>'

The review body must start with either:
- '## ✅ Approved' — if all requirements are satisfied
- '## ❌ Not Approved' — if any requirements are missing or broken

Be thorough but concise. Focus on the requirements, not style.
"
