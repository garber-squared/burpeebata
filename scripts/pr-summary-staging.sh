#!/bin/bash

# Generate a staging PR summary by collecting all milestone issues and summarizing changes
# Usage: ./pr-summary-staging.sh
# Must be on the 'staging' branch. Milestone is derived from package.json version.

set -e
unset ANTHROPIC_API_KEY

if ! command -v claude &>/dev/null; then
    echo "Error: 'claude' CLI is not installed or not in PATH."
    echo "Install it from: https://docs.anthropic.com/en/docs/claude-code/overview"
    exit 1
fi

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
DIFF_FILE_NAME_ONLY="diff-name-only.txt"
MILESTONE_ISSUES_FILE="docs/MILESTONE_ISSUES.md"
OUTPUT_FILE="docs/PR_SUMMARY.md"

EXCLUDES=(
    ":(exclude)diff.txt"
    ":(exclude)diff-name-only.txt"
    ":(exclude)docs/PR_SUMMARY.md"
    ":(exclude)docs/MILESTONE_ISSUES.md"
)

# --- Step 1: Validate branch and derive milestone from package.json ---

CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")

if [[ "$CURRENT_BRANCH" != "staging" ]]; then
    echo -e "${RED}❌ Error: Branch '${CURRENT_BRANCH}' is not 'staging'${NC}"
    echo "This script must be run from the staging branch."
    exit 1
fi

if [[ ! -f package.json ]]; then
    echo -e "${RED}❌ Error: package.json not found in $(pwd)${NC}"
    exit 1
fi

PACKAGE_VERSION=$(jq -r '.version' package.json 2>/dev/null || echo "")
if [[ -z "$PACKAGE_VERSION" || "$PACKAGE_VERSION" == "null" ]]; then
    echo -e "${RED}❌ Error: Could not read version from package.json${NC}"
    exit 1
fi

MILESTONE_NAME="v${PACKAGE_VERSION}"

echo -e "${BLUE}🚀 Staging PR Summary for ${MILESTONE_NAME}${NC}"
echo "   Branch:  ${CURRENT_BRANCH}"
echo "   Version: ${PACKAGE_VERSION} (from package.json)"
echo ""

# --- Step 2: Generate diff against main ---

echo -e "${YELLOW}📊 Generating diff against main...${NC}"
git diff main --name-only -- . "${EXCLUDES[@]}" > "$DIFF_FILE_NAME_ONLY"

CHANGED_FILES=$(wc -l < "$DIFF_FILE_NAME_ONLY")
if [ "$CHANGED_FILES" -eq 0 ]; then
    echo -e "${RED}❌ Error: No changes found against main${NC}"
    rm -f "$DIFF_FILE_NAME_ONLY"
    exit 1
fi
echo -e "${GREEN}   ✓ Found ${CHANGED_FILES} changed files${NC}"
echo ""

# --- Step 3: Find GitHub Milestone ---

echo -e "${YELLOW}🔍 Looking up milestone '${MILESTONE_NAME}'...${NC}"

MILESTONE_JSON=$(gh api repos/{owner}/{repo}/milestones --paginate -q ".[] | select(.title == \"${MILESTONE_NAME}\")" 2>/dev/null || echo "")

if [ -z "$MILESTONE_JSON" ]; then
    echo -e "${RED}❌ Error: Milestone '${MILESTONE_NAME}' not found on GitHub${NC}"
    echo "Create the milestone first, or check the name matches exactly."
    exit 1
fi

MILESTONE_NUMBER=$(echo "$MILESTONE_JSON" | jq -r '.number')
MILESTONE_OPEN=$(echo "$MILESTONE_JSON" | jq -r '.open_issues')
MILESTONE_CLOSED=$(echo "$MILESTONE_JSON" | jq -r '.closed_issues')
MILESTONE_TOTAL=$((MILESTONE_OPEN + MILESTONE_CLOSED))

echo -e "${GREEN}   ✓ Found milestone #${MILESTONE_NUMBER}: ${MILESTONE_NAME} (${MILESTONE_TOTAL} issues: ${MILESTONE_CLOSED} closed, ${MILESTONE_OPEN} open)${NC}"
echo ""

# --- Step 4: Fetch all issues in milestone and write to MILESTONE_ISSUES.md ---

echo -e "${YELLOW}📝 Fetching issues for milestone '${MILESTONE_NAME}'...${NC}"

mkdir -p docs

# Fetch all issues (open + closed) assigned to this milestone
ISSUES_JSON=$(gh api "repos/{owner}/{repo}/issues?milestone=${MILESTONE_NUMBER}&state=all&per_page=100" --paginate 2>/dev/null || echo "[]")

# Filter out pull requests (issues API includes PRs)
ISSUE_NUMBERS=$(echo "$ISSUES_JSON" | jq -r '.[] | select(.pull_request == null) | .number')

if [ -z "$ISSUE_NUMBERS" ]; then
    echo -e "${RED}❌ Error: No issues found in milestone '${MILESTONE_NAME}'${NC}"
    exit 1
fi

ISSUE_COUNT=$(echo "$ISSUE_NUMBERS" | wc -l)
echo -e "${GREEN}   ✓ Found ${ISSUE_COUNT} issues${NC}"

# Write header
{
    echo "# Milestone: ${MILESTONE_NAME}"
    echo ""
    echo "**Generated:** $(date '+%Y-%m-%d %H:%M:%S')"
    echo "**Issues:** ${ISSUE_COUNT}"
    echo ""
    echo "---"
    echo ""
} > "$MILESTONE_ISSUES_FILE"

# Fetch and append each issue
COUNTER=0
for ISSUE_NUM in $ISSUE_NUMBERS; do
    COUNTER=$((COUNTER + 1))
    echo -e "${YELLOW}   [${COUNTER}/${ISSUE_COUNT}] Fetching issue #${ISSUE_NUM}...${NC}"

    ISSUE_VIEW=$(gh issue view "$ISSUE_NUM" --json number,title,body,state,labels,assignees,url 2>/dev/null || echo "")

    if [ -z "$ISSUE_VIEW" ]; then
        echo -e "${RED}   ⚠️  Could not fetch issue #${ISSUE_NUM}, skipping${NC}"
        continue
    fi

    ISSUE_TITLE=$(echo "$ISSUE_VIEW" | jq -r '.title')
    ISSUE_BODY=$(echo "$ISSUE_VIEW" | jq -r '.body // "_No description provided_"')
    ISSUE_STATE=$(echo "$ISSUE_VIEW" | jq -r '.state')
    ISSUE_URL=$(echo "$ISSUE_VIEW" | jq -r '.url')
    ISSUE_LABELS=$(echo "$ISSUE_VIEW" | jq -r '[.labels[].name] | join(", ") // "None"')

    {
        echo "## Issue #${ISSUE_NUM}: ${ISSUE_TITLE}"
        echo ""
        echo "**State:** ${ISSUE_STATE} | **Labels:** ${ISSUE_LABELS}"
        echo "**URL:** ${ISSUE_URL}"
        echo ""
        echo "${ISSUE_BODY}"
        echo ""
        echo "---"
        echo ""
    } >> "$MILESTONE_ISSUES_FILE"

    echo -e "${GREEN}   ✓ #${ISSUE_NUM}: ${ISSUE_TITLE}${NC}"
done

echo ""
echo -e "${GREEN}✅ Saved ${ISSUE_COUNT} issues to ${MILESTONE_ISSUES_FILE}${NC}"
echo ""

# --- Step 5: Generate PR summary with Claude ---

echo -e "${BLUE}🤖 Generating staging PR summary with Claude...${NC}"
echo ""

unset CLAUDECODE
claude -p "You are generating a staging-to-main release PR summary for milestone ${MILESTONE_NAME}.

Read the following files:
1. docs/MILESTONE_ISSUES.md — contains all issues in this milestone
2. diff-name-only.txt — list of files changed in this release (staging vs main)

For each issue in the milestone:
- Using 'gh issue view <number>', read the issue for full context if needed
- Determine which changed files (from diff-name-only.txt) are relevant to the issue
- Read only source code files relevant to the issue to understand what was implemented
- Do not read test files, documentation files, or configuration files unless they are essential
- Infer the intent of migration files from their filenames and the context of the issue
- Ascertain whether the code changes satisfy the issue requirements
- Assess completion percentage: what proportion of the issue's acceptance criteria / requirements are satisfied by the code changes

Then produce a release PR summary in this format:

# Release ${MILESTONE_NAME}

## Summary
A brief overview of this release (2-3 sentences).

## Issues

List each issue as a bullet point with the issue number, completion percentage, and completion details after an m dash. Do not include the issue title — GitHub auto-renders the issue number as a link with the title:
- **#<number>** (<completion>%) — completion details

For example:
- **#142** (100%) — fully addressed
- **#155** (75%) — partially addressed, missing toggle in settings

## Key Changes
Bullet points summarizing the most important changes across all issues.

## Breaking Changes
List any breaking changes or migration notes. If none, write 'None.'

## Notes
Any additional notes for reviewers.

Do not use tables. Format as markdown suitable for a GitHub PR description.
Do not include any preamble, explanation, or commentary. Output only the markdown PR summary.
" > "$OUTPUT_FILE"

# Display the generated summary
echo ""
bat "$OUTPUT_FILE"

# Copy to clipboard
if [ -n "$WAYLAND_DISPLAY" ]; then
    CLIP_CMD="wl-copy"
else
    CLIP_CMD="xclip -selection clipboard"
fi

cat "$OUTPUT_FILE" | $CLIP_CMD

echo ""
echo -e "${GREEN}✅ Saved to ${OUTPUT_FILE} and copied to clipboard${NC}"

# Update PR description if PR exists and description is empty
PR_NUMBER=$(gh pr view --json number --template '{{.number}}' 2>/dev/null || echo "")
if [ -n "$PR_NUMBER" ]; then
    PR_BODY=$(gh pr view --json body --template '{{.body}}' 2>/dev/null || echo "")
    if [ -z "$PR_BODY" ]; then
        echo -e "${YELLOW}📝 Updating PR #${PR_NUMBER} description...${NC}"
        gh pr edit "$PR_NUMBER" --body-file "$OUTPUT_FILE"
        echo -e "${GREEN}✅ PR description updated${NC}"
    else
        echo -e "${BLUE}ℹ️  PR #${PR_NUMBER} already has a description, skipping update${NC}"
    fi
fi
