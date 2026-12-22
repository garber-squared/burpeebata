#!/bin/bash

# Update a GitHub PR with labels, project, milestone, and linked issues
# Usage: ./pr-update.sh [PR_NUMBER]
# If a PR is open for the current branch, uses that PR number automatically.

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

REPO="buildsideby/my-sideby-ai"
PROJECT_URL="https://github.com/orgs/buildsideby/projects/2"
PROJECT_TITLE=""

# ── Resolve PR number ──────────────────────────────────────────────

PR_NUMBER=$(gh pr view --json number -q '.number' 2>/dev/null || echo "")

if [[ -n "$PR_NUMBER" ]]; then
    PR_TITLE=$(gh pr view "$PR_NUMBER" --json title -q '.title')
    echo -e "${GREEN}✅ Found open PR #${PR_NUMBER}: ${PR_TITLE}${NC}"
else
    if [[ -z "$1" ]]; then
        echo -e "${RED}❌ No open PR for current branch and no PR number provided${NC}"
        echo "Usage: $0 [PR_NUMBER]"
        exit 1
    fi
    PR_NUMBER="$1"
    PR_TITLE=$(gh pr view "$PR_NUMBER" --json title -q '.title' 2>/dev/null)
    if [[ -z "$PR_TITLE" ]]; then
        echo -e "${RED}❌ PR #${PR_NUMBER} not found${NC}"
        exit 1
    fi
    echo -e "${GREEN}✅ Using PR #${PR_NUMBER}: ${PR_TITLE}${NC}"
fi

echo ""

# ── Resolve project title (needed for --add-project) ──────────────

PROJECT_TITLE=$(gh api graphql -f query='
  query {
    organization(login: "buildsideby") {
      projectV2(number: 2) {
        title
      }
    }
  }
' -q '.data.organization.projectV2.title' 2>/dev/null || echo "")

if [[ -z "$PROJECT_TITLE" ]]; then
    echo -e "${YELLOW}⚠️  Could not resolve project title for project #2, will skip project assignment${NC}"
fi

# ── Labels (multi-select) ─────────────────────────────────────────

echo -e "${BLUE}📋 Select labels (TAB to select, ENTER to confirm):${NC}"
LABELS=$(gh label list --limit 100 --json name -q '.[].name' | sort | \
    fzf --multi --height=15 --border --prompt="Labels > " --header="TAB=toggle, ENTER=confirm" || true)

if [[ -n "$LABELS" ]]; then
    echo -e "${CYAN}   Selected:${NC} $(echo "$LABELS" | paste -sd', ')"
else
    echo -e "${YELLOW}   No labels selected${NC}"
fi

echo ""

# ── Milestone (single-select) ─────────────────────────────────────

echo -e "${BLUE}🏁 Select milestone (ENTER to confirm):${NC}"
MILESTONE=$(gh api repos/${REPO}/milestones --jq '.[].title' | sort | \
    fzf --height=15 --border --prompt="Milestone > " --header="ENTER=confirm" || true)

if [[ -n "$MILESTONE" ]]; then
    echo -e "${CYAN}   Selected:${NC} $MILESTONE"
else
    echo -e "${YELLOW}   No milestone selected${NC}"
fi

echo ""

# ── Development / Linked Issues (multi-select) ────────────────────

echo -e "${BLUE}🔗 Select issues to link (TAB to select, ENTER to confirm):${NC}"
ISSUES=$(gh api graphql -f query='
  query {
    repository(owner: "buildsideby", name: "my-sideby-ai") {
      issues(first: 100, states: OPEN, orderBy: {field: UPDATED_AT, direction: DESC}) {
        nodes {
          number
          title
        }
      }
    }
  }
' -q '.data.repository.issues.nodes[] | "#\(.number) \(.title)"' | \
    fzf --multi --height=20 --border --prompt="Issues > " --header="TAB=toggle, ENTER=confirm" || true)

if [[ -n "$ISSUES" ]]; then
    echo -e "${CYAN}   Selected:${NC}"
    echo "$ISSUES" | sed 's/^/   /'
else
    echo -e "${YELLOW}   No issues selected${NC}"
fi

echo ""

# ── Confirm ───────────────────────────────────────────────────────

echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${BLUE}📝 PR #${PR_NUMBER}: ${PR_TITLE}${NC}"
echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "   Assignee:    sideby-alex"
[[ -n "$LABELS" ]]        && echo -e "   Labels:      $(echo "$LABELS" | paste -sd', ')"
[[ -n "$PROJECT_TITLE" ]] && echo -e "   Project:     $PROJECT_TITLE"
[[ -n "$MILESTONE" ]]     && echo -e "   Milestone:   $MILESTONE"
[[ -n "$ISSUES" ]]        && echo -e "   Development: $(echo "$ISSUES" | paste -sd', ')"
echo ""

read -p "Apply changes? (Y/n) " -n 1 -r
echo
if [[ "$REPLY" =~ ^[Nn]$ ]]; then
    echo -e "${YELLOW}Aborted.${NC}"
    exit 0
fi

# ── Apply changes ─────────────────────────────────────────────────

echo ""
echo -e "${BLUE}🔄 Updating PR #${PR_NUMBER}...${NC}"

# Build gh pr edit command arguments
EDIT_ARGS=("$PR_NUMBER" "--add-assignee" "sideby-alex")

# Add labels
if [[ -n "$LABELS" ]]; then
    while IFS= read -r label; do
        EDIT_ARGS+=("--add-label" "$label")
    done <<< "$LABELS"
fi

# Add project
if [[ -n "$PROJECT_TITLE" ]]; then
    EDIT_ARGS+=("--add-project" "$PROJECT_TITLE")
fi

# Add milestone
if [[ -n "$MILESTONE" ]]; then
    EDIT_ARGS+=("--milestone" "$MILESTONE")
fi

gh pr edit "${EDIT_ARGS[@]}"
echo -e "${GREEN}   ✅ PR metadata updated${NC}"

# ── Link issues via closing keywords in PR body ──────────────────

if [[ -n "$ISSUES" ]]; then
    # Extract issue numbers
    ISSUE_NUMBERS=$(echo "$ISSUES" | grep -oE '#[0-9]+' | tr -d '#')

    # Build closing keywords block
    CLOSES_BLOCK=""
    while IFS= read -r num; do
        CLOSES_BLOCK+="Closes #${num}"$'\n'
    done <<< "$ISSUE_NUMBERS"
    CLOSES_BLOCK=$(echo "$CLOSES_BLOCK" | sed '/^$/d')

    # Get current PR body
    CURRENT_BODY=$(gh pr view "$PR_NUMBER" --json body -q '.body')

    # Remove any existing "Closes #" lines to avoid duplicates
    CLEAN_BODY=$(echo "$CURRENT_BODY" | grep -v '^Closes #[0-9]\+$' | sed -e :a -e '/^\n*$/{$d;N;ba}')

    # Append closing keywords
    NEW_BODY="${CLEAN_BODY}

${CLOSES_BLOCK}"

    gh pr edit "$PR_NUMBER" --body "$NEW_BODY"
    echo -e "${GREEN}   ✅ Linked issues: $(echo "$ISSUE_NUMBERS" | sed 's/^/#/' | paste -sd', ')${NC}"
fi

echo ""
echo -e "${GREEN}✅ Done! PR #${PR_NUMBER} updated successfully${NC}"
echo -e "   ${BLUE}$(gh pr view "$PR_NUMBER" --json url -q '.url')${NC}"
