#!/usr/bin/env bash
set -euo pipefail

# Wrap uncommitted changes into a GitHub issue + feature branch + PR

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

for cmd in gh git; do
    if ! command -v "$cmd" &>/dev/null; then
        echo -e "${RED}❌ Required command not found: $cmd${NC}" >&2
        exit 1
    fi
done

if ! git rev-parse --git-dir &>/dev/null; then
    echo -e "${RED}❌ Not in a git repository${NC}" >&2
    exit 1
fi

# ── Step 1–2: Prompts ─────────────────────────────────────────────

read -rp "Issue title: " ISSUE_TITLE
if [[ -z "$ISSUE_TITLE" ]]; then
    echo -e "${RED}❌ Issue title is required${NC}" >&2
    exit 1
fi

read -rp "Base branch [staging]: " BASE_BRANCH
BASE_BRANCH="${BASE_BRANCH:-staging}"

# ── Step 3: Generate issue body ───────────────────────────────────

DIFF_STAT=$(git diff "$BASE_BRANCH" --stat 2>/dev/null || true)
UNCOMMITTED=$(git status --short 2>/dev/null || true)

ISSUE_BODY="## Changes"$'\n\n'

if [[ -n "$DIFF_STAT" ]]; then
    ISSUE_BODY+="### Files changed vs \`$BASE_BRANCH\`:"$'\n\n'
    ISSUE_BODY+="\`\`\`"$'\n'"$DIFF_STAT"$'\n'"\`\`\`"$'\n\n'
fi

if [[ -n "$UNCOMMITTED" ]]; then
    ISSUE_BODY+="### Uncommitted changes:"$'\n\n'
    ISSUE_BODY+="\`\`\`"$'\n'"$UNCOMMITTED"$'\n'"\`\`\`"$'\n'
fi

# ── Step 4: Infer labels ──────────────────────────────────────────

CHANGED_FILES=$(git diff "$BASE_BRANCH" --name-only 2>/dev/null || true)
UNCOMMITTED_FILES=$(git status --short 2>/dev/null | awk '{print $2}' || true)
ALL_FILES=$(printf '%s\n%s' "$CHANGED_FILES" "$UNCOMMITTED_FILES")

LABELS="bug"

if echo "$ALL_FILES" | grep -qE 'pubspec\.(yaml|lock)$'; then
    LABELS="$LABELS,dependencies"
fi

if echo "$ALL_FILES" | grep -qE '^\.github/(workflows|actions)/|^Makefile$|^scripts/'; then
    LABELS="$LABELS,devops"
fi

if echo "$ALL_FILES" | grep -qE 'lib/core/(network|api|services)/|_service\.dart$|_repository\.dart$|_datasource\.dart$'; then
    LABELS="$LABELS,api"
fi

if echo "$ALL_FILES" | grep -qE 'lib/features/.*/presentation/|_screen\.dart$|_widget\.dart$|_page\.dart$'; then
    LABELS="$LABELS,UX"
fi

if echo "$ALL_FILES" | grep -qE '(stripe|google_maps|push_notification|firebase|fcm|onesignal)'; then
    LABELS="$LABELS,integration"
fi

if echo "$ALL_FILES" | grep -qE '^android/'; then
    LABELS="$LABELS,platform: android"
fi

if echo "$ALL_FILES" | grep -qE '^ios/'; then
    LABELS="$LABELS,platform: ios"
fi

if echo "$ALL_FILES" | grep -qE '^web/'; then
    LABELS="$LABELS,platform: web"
fi

if echo "$ALL_FILES" | grep -qE '\.md$|^docs/'; then
    LABELS="$LABELS,documentation"
fi

# ── Step 5: Create issue ──────────────────────────────────────────

echo -e "${BLUE}📝 Creating GitHub issue...${NC}"
echo -e "   Title:  $ISSUE_TITLE"
echo -e "   Labels: $LABELS"
echo -e "   Base:   $BASE_BRANCH"
echo ""

LABEL_ARGS=()
IFS=',' read -ra _label_list <<< "$LABELS"
for _lbl in "${_label_list[@]}"; do
    LABEL_ARGS+=("--label" "$_lbl")
done

ISSUE_URL=$(gh issue create \
    --title "$ISSUE_TITLE" \
    --body "$ISSUE_BODY" \
    "${LABEL_ARGS[@]}" \
    --assignee @me)

ISSUE_NUMBER=$(echo "$ISSUE_URL" | grep -oE '[0-9]+$')
echo -e "${GREEN}✅ Created issue #${ISSUE_NUMBER}: ${ISSUE_URL}${NC}"

# ── Step 6: Slugify title → FEATURE_BRANCH_TITLE ─────────────────

STOP_WORDS_RE='^(a|an|the|is|are|was|were|be|been|being|have|has|had|do|does|did|will|would|could|should|may|might|shall|can|to|in|on|at|by|for|of|and|or|but|nor|so|yet|both|either|neither|not|with|from|into|through|during|before|after|above|below|up|down|out|off|over|under|again)$'

FEATURE_BRANCH_TITLE=$(echo "$ISSUE_TITLE" | \
    tr '[:upper:]' '[:lower:]' | \
    tr -cs 'a-z0-9' ' ' | \
    tr -s ' ' | \
    tr ' ' '\n' | \
    grep -vE "$STOP_WORDS_RE" | \
    tr '\n' '-' | \
    sed 's/-*$//' | \
    cut -c1-50 | \
    sed 's/-*$//')

FEATURE_BRANCH_TITLE="${FEATURE_BRANCH_TITLE:-hotfix}"

BRANCH_NAME="${ISSUE_NUMBER}-${FEATURE_BRANCH_TITLE}"
echo -e "${BLUE}🌿 Branch name: ${BRANCH_NAME}${NC}"

# ── Steps 7–9: Create branch + checkout, restoring uncommitted changes

STASHED=false
if ! git diff --quiet 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
    echo -e "${BLUE}📦 Stashing uncommitted changes...${NC}"
    git stash push -u -m "fix-pr: $ISSUE_TITLE"
    STASHED=true
fi

echo -e "${BLUE}🌿 Creating and checking out branch '${BRANCH_NAME}'...${NC}"
gh issue develop "$ISSUE_NUMBER" --base "$BASE_BRANCH" --name "$BRANCH_NAME" --checkout

if $STASHED; then
    echo -e "${BLUE}📦 Restoring uncommitted changes...${NC}"
    git stash pop
fi

# ── Steps 10–12: Stage, commit, push ─────────────────────────────

echo -e "${BLUE}📦 Staging changes...${NC}"
git add -A

echo -e "${BLUE}💾 Committing...${NC}"
git commit -m "fix: $ISSUE_TITLE"

echo -e "${BLUE}🚀 Pushing...${NC}"
git push -u origin "$BRANCH_NAME"

# ── Steps 13–15: PR + review loop ────────────────────────────────

echo -e "${BLUE}📬 Creating PR...${NC}"
gh pr create \
    --title "fix: $ISSUE_TITLE" \
    --body "Closes #${ISSUE_NUMBER}" \
    --base "$BASE_BRANCH" \
    "${LABEL_ARGS[@]}"

gh pr view --web

make pr-summary && make pr-wait-reviews
