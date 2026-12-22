#!/usr/bin/env bash
#
# branch-realign.sh
#
# Realigns a feature branch onto a base branch by squashing all divergent
# commits into a single clean commit. This fixes the common problem where
# a PR shows dozens of commits from merge history when there should only
# be one or two actual feature commits.
#
# Usage:
#   ./scripts/branch-realign.sh <feature-branch> <base-branch> [options]
#
# Options:
#   --dry-run              Preview changes without modifying anything
#   --only <glob> ...      Only include files matching these patterns (repeatable)
#   --exclude <glob> ...   Exclude files matching these patterns (repeatable)
#
# Examples:
#   ./scripts/branch-realign.sh 829-filter-ideas-by-multiple-badges release/v1.1.7
#   ./scripts/branch-realign.sh my-feature staging --dry-run
#   ./scripts/branch-realign.sh my-feature main --exclude "migrations/*" --exclude "*.sql"
#   ./scripts/branch-realign.sh my-feature main --only "src/*" --only "tests/*"
#
# What it does:
#   1. Fetches latest from origin
#   2. Computes the diff between base and feature branch
#   3. Creates a new branch from the base branch tip
#   4. Applies the diff as a single commit
#   5. Force-pushes to update the feature branch on origin
#
# Safety:
#   - Creates a backup branch before any destructive operation
#   - Supports --dry-run to preview without making changes
#   - Aborts cleanly on any error

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

DRY_RUN=false
EXCLUDE_PATTERNS=()
ONLY_PATTERNS=()

usage() {
    echo "Usage: $0 <feature-branch> <base-branch> [options]"
    echo ""
    echo "Realigns a feature branch onto a base branch with a clean commit history."
    echo ""
    echo "Arguments:"
    echo "  feature-branch       The branch to realign (e.g., 829-filter-ideas-by-multiple-badges)"
    echo "  base-branch          The target branch to rebase onto (e.g., release/v1.1.7, staging, main)"
    echo ""
    echo "Options:"
    echo "  --dry-run            Preview changes without modifying anything"
    echo "  --exclude <glob>     Exclude files matching this pattern (repeatable)"
    echo "  --only <glob>        Only include files matching this pattern (repeatable)"
    exit 1
}

log() { echo -e "${GREEN}[realign]${NC} $1"; }
warn() { echo -e "${YELLOW}[realign]${NC} $1"; }
error() { echo -e "${RED}[realign]${NC} $1" >&2; }
info() { echo -e "${CYAN}[realign]${NC} $1"; }

# Parse arguments
if [[ $# -lt 2 ]]; then
    usage
fi

FEATURE_BRANCH="$1"
BASE_BRANCH="$2"
shift 2

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --exclude)
            [[ $# -lt 2 ]] && { error "--exclude requires a pattern argument"; usage; }
            EXCLUDE_PATTERNS+=("$2"); shift 2 ;;
        --only)
            [[ $# -lt 2 ]] && { error "--only requires a pattern argument"; usage; }
            ONLY_PATTERNS+=("$2"); shift 2 ;;
        *) error "Unknown argument: $1"; usage ;;
    esac
done

# Ensure we're in a git repo
if ! git rev-parse --is-inside-work-tree &>/dev/null; then
    error "Not inside a git repository."
    exit 1
fi

# Ensure working tree is clean
if ! git diff --quiet HEAD 2>/dev/null || ! git diff --cached --quiet HEAD 2>/dev/null; then
    error "Working tree is dirty. Please commit or stash your changes first."
    exit 1
fi

ORIGINAL_BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD)
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_BRANCH="backup/${FEATURE_BRANCH}_${TIMESTAMP}"

log "Fetching latest from origin..."
git fetch origin "$FEATURE_BRANCH" "$BASE_BRANCH" --quiet

# Validate branches exist on remote
if ! git rev-parse "origin/$FEATURE_BRANCH" &>/dev/null; then
    error "Branch 'origin/$FEATURE_BRANCH' does not exist."
    exit 1
fi
if ! git rev-parse "origin/$BASE_BRANCH" &>/dev/null; then
    error "Branch 'origin/$BASE_BRANCH' does not exist."
    exit 1
fi

# Show current state
CURRENT_COMMIT_COUNT=$(git rev-list --count "origin/$BASE_BRANCH..origin/$FEATURE_BRANCH")
CURRENT_MERGE_COUNT=$(git rev-list --count --merges "origin/$BASE_BRANCH..origin/$FEATURE_BRANCH")
FEATURE_TIP=$(git rev-parse --short "origin/$FEATURE_BRANCH")
BASE_TIP=$(git rev-parse --short "origin/$BASE_BRANCH")

echo ""
info "=== Current State ==="
info "Feature branch:  $FEATURE_BRANCH ($FEATURE_TIP)"
info "Base branch:     $BASE_BRANCH ($BASE_TIP)"
info "Commits in PR:   $CURRENT_COMMIT_COUNT ($CURRENT_MERGE_COUNT merges)"
echo ""

# Build path filter arguments for git diff
DIFF_PATH_ARGS=()
if [[ ${#ONLY_PATTERNS[@]} -gt 0 ]]; then
    DIFF_PATH_ARGS+=("--")
    for pattern in "${ONLY_PATTERNS[@]}"; do
        DIFF_PATH_ARGS+=("$pattern")
    done
elif [[ ${#EXCLUDE_PATTERNS[@]} -gt 0 ]]; then
    DIFF_PATH_ARGS+=("--")
    for pattern in "${EXCLUDE_PATTERNS[@]}"; do
        DIFF_PATH_ARGS+=(":!$pattern")
    done
fi

# Show the full diff summary (unfiltered) for context
FULL_DIFF_STAT=$(git diff --stat "origin/$BASE_BRANCH" "origin/$FEATURE_BRANCH")
if [[ -z "$FULL_DIFF_STAT" ]]; then
    warn "No differences between $BASE_BRANCH and $FEATURE_BRANCH. Nothing to do."
    exit 0
fi

# Show the filtered diff summary
DIFF_STAT=$(git diff --stat "origin/$BASE_BRANCH" "origin/$FEATURE_BRANCH" "${DIFF_PATH_ARGS[@]}")
if [[ -z "$DIFF_STAT" ]]; then
    warn "No differences after applying path filters. Nothing to do."
    exit 0
fi

if [[ ${#ONLY_PATTERNS[@]} -gt 0 || ${#EXCLUDE_PATTERNS[@]} -gt 0 ]]; then
    info "=== All Files Changed (unfiltered) ==="
    echo "$FULL_DIFF_STAT"
    echo ""
    if [[ ${#EXCLUDE_PATTERNS[@]} -gt 0 ]]; then
        info "=== Excluding: ${EXCLUDE_PATTERNS[*]} ==="
    fi
    if [[ ${#ONLY_PATTERNS[@]} -gt 0 ]]; then
        info "=== Only including: ${ONLY_PATTERNS[*]} ==="
    fi
fi

info "=== Files to Apply ==="
echo "$DIFF_STAT"
echo ""

# Build a commit message from the feature branch's non-merge commits
# Collect unique commit messages from the feature branch
COMMIT_MESSAGES=$(git log --oneline --no-merges "origin/$BASE_BRANCH..origin/$FEATURE_BRANCH" \
    --format="%s" | sort -u)

# Try to get the PR title from gh if available
PR_TITLE=""
if command -v gh &>/dev/null; then
    PR_TITLE=$(gh pr list --head "$FEATURE_BRANCH" --json title --jq '.[0].title' 2>/dev/null || true)
fi

if [[ -n "$PR_TITLE" ]]; then
    COMMIT_MSG="$PR_TITLE

Squashed from branch '$FEATURE_BRANCH' realigned onto '$BASE_BRANCH'.

Original commits:
$(echo "$COMMIT_MESSAGES" | sed 's/^/- /')"
else
    COMMIT_MSG="Squashed: $FEATURE_BRANCH

Realigned onto '$BASE_BRANCH'.

Original commits:
$(echo "$COMMIT_MESSAGES" | sed 's/^/- /')"
fi

info "=== Proposed Commit Message ==="
echo "$COMMIT_MSG"
echo ""

if $DRY_RUN; then
    warn "=== DRY RUN — no changes will be made ==="
    info "Would create backup branch: $BACKUP_BRANCH"
    info "Would create new branch from origin/$BASE_BRANCH"
    info "Would apply filtered diff and create 1 squashed commit"
    info "Would force-push to origin/$FEATURE_BRANCH"
    if [[ ${#EXCLUDE_PATTERNS[@]} -gt 0 ]]; then
        info "Excluding patterns: ${EXCLUDE_PATTERNS[*]}"
    fi
    if [[ ${#ONLY_PATTERNS[@]} -gt 0 ]]; then
        info "Only including patterns: ${ONLY_PATTERNS[*]}"
    fi
    exit 0
fi

# Confirm before proceeding
echo ""
warn "This will FORCE-PUSH to origin/$FEATURE_BRANCH."
warn "A backup will be saved as: $BACKUP_BRANCH"
read -rp "Proceed? (y/N): " CONFIRM
if [[ "$CONFIRM" != "y" && "$CONFIRM" != "Y" ]]; then
    log "Aborted."
    exit 0
fi

# Create backup of the current feature branch
log "Creating backup branch: $BACKUP_BRANCH"
git branch "$BACKUP_BRANCH" "origin/$FEATURE_BRANCH"

# Create a temporary branch from the base
TEMP_BRANCH="realign-temp-$$"
log "Creating temporary branch from origin/$BASE_BRANCH..."
git checkout -b "$TEMP_BRANCH" "origin/$BASE_BRANCH" --quiet

# Apply the filtered diff from the feature branch onto the base
log "Applying diff from $FEATURE_BRANCH onto $BASE_BRANCH..."
if ! git diff "origin/$BASE_BRANCH" "origin/$FEATURE_BRANCH" "${DIFF_PATH_ARGS[@]}" | git apply --index --3way; then
    error "Failed to apply diff cleanly. There may be conflicts."
    error "Restoring original state..."
    git checkout "$ORIGINAL_BRANCH" --quiet
    git branch -D "$TEMP_BRANCH" 2>/dev/null
    exit 1
fi

# Commit the squashed changes
log "Creating squashed commit..."
git commit -m "$COMMIT_MSG" --quiet

NEW_COMMIT=$(git rev-parse --short HEAD)

# Force-push to the feature branch on origin
log "Force-pushing to origin/$FEATURE_BRANCH..."
git push origin "$TEMP_BRANCH:$FEATURE_BRANCH" --force

# Clean up: go back to original branch and delete temp branch
log "Cleaning up..."
git checkout "$ORIGINAL_BRANCH" --quiet
git branch -D "$TEMP_BRANCH" --quiet

echo ""
info "=== Done ==="
info "Feature branch:   $FEATURE_BRANCH"
info "New commit:        $NEW_COMMIT"
info "Commits in PR:     1 (was $CURRENT_COMMIT_COUNT)"
info "Backup branch:     $BACKUP_BRANCH"
echo ""
log "PR #$(gh pr list --head "$FEATURE_BRANCH" --json number --jq '.[0].number' 2>/dev/null || echo '?') should now show a clean history."
log "To delete the backup later: git branch -D $BACKUP_BRANCH"
