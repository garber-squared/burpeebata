#!/usr/bin/env bash
#
# branch-realign-cherry-pick.sh
#
# Realigns a feature branch that has diverged significantly from its target
# branch (e.g. staging, release/v1.x.x) by cherry-picking only the commits
# that are net-new onto a fresh branch off the target tip, then hard-resetting
# the feature branch onto that fresh branch.
#
# Use this when:
#   - The feature branch shares a long-ago merge-base with the target.
#   - Most of the "ahead" commits have already landed on the target via
#     squash-merges (different SHAs, same content).
#   - A plain merge would surface ghost conflicts and a plain rebase would
#     replay dozens of already-applied commits.
#
# Prefer branch-realign.sh when you want a single squashed commit.
# Prefer this script when you want to preserve individual commits.
#
# Usage:
#   ./scripts/branch-realign-cherry-pick.sh <feature-branch> <target-branch> [options]
#
# Options:
#   --dry-run            Preview without modifying anything
#   --commits <list>     Comma- or space-separated commit SHAs to cherry-pick
#                        (skips auto-detection of unique commits)
#   --pick-branch <name> Override the cherry-pick branch name
#                        (default: cherry-pick/<feature-branch>-<timestamp>)
#   --push               Force-push the realigned feature branch to origin
#                        after a successful local realignment
#
# Examples:
#   ./scripts/branch-realign-cherry-pick.sh 1094-assigned-reflection-manual-complete release/v1.2.9
#   ./scripts/branch-realign-cherry-pick.sh my-feature staging --commits "615a9a55"
#   ./scripts/branch-realign-cherry-pick.sh my-feature staging --dry-run

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

DRY_RUN=false
PUSH=false
PICK_BRANCH_OVERRIDE=""
MANUAL_COMMITS=""

usage() {
    echo "Usage: $0 <feature-branch> <target-branch> [options]"
    echo ""
    echo "Realigns a diverged feature branch onto the target via cherry-pick."
    echo ""
    echo "Arguments:"
    echo "  feature-branch       Branch to realign (must exist on origin)"
    echo "  target-branch        Target branch (e.g. staging, release/v1.2.9)"
    echo ""
    echo "Options:"
    echo "  --dry-run            Preview without modifying anything"
    echo "  --commits <list>     Comma- or space-separated SHAs to cherry-pick"
    echo "  --pick-branch <name> Override generated cherry-pick branch name"
    echo "  --push               Force-push feature branch to origin after reset"
    exit 1
}

log()  { echo -e "${GREEN}[cherry-realign]${NC} $1"; }
warn() { echo -e "${YELLOW}[cherry-realign]${NC} $1"; }
err()  { echo -e "${RED}[cherry-realign]${NC} $1" >&2; }
info() { echo -e "${CYAN}[cherry-realign]${NC} $1"; }

if [[ $# -lt 2 ]]; then
    usage
fi

FEATURE_BRANCH="$1"
TARGET_BRANCH="$2"
shift 2

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --push)    PUSH=true; shift ;;
        --commits)
            [[ $# -lt 2 ]] && { err "--commits requires an argument"; usage; }
            MANUAL_COMMITS="$2"; shift 2 ;;
        --pick-branch)
            [[ $# -lt 2 ]] && { err "--pick-branch requires an argument"; usage; }
            PICK_BRANCH_OVERRIDE="$2"; shift 2 ;;
        *) err "Unknown argument: $1"; usage ;;
    esac
done

if ! git rev-parse --is-inside-work-tree &>/dev/null; then
    err "Not inside a git repository."
    exit 1
fi

if ! git diff --quiet HEAD 2>/dev/null || ! git diff --cached --quiet HEAD 2>/dev/null; then
    err "Working tree is dirty. Commit or stash before running."
    exit 1
fi

ORIGINAL_BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD)
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_BRANCH="backup/${FEATURE_BRANCH}_${TIMESTAMP}"

if [[ -n "$PICK_BRANCH_OVERRIDE" ]]; then
    PICK_BRANCH="$PICK_BRANCH_OVERRIDE"
else
    PICK_BRANCH="cherry-pick/${FEATURE_BRANCH}-${TIMESTAMP}"
fi

log "Fetching latest from origin..."
git fetch origin "$FEATURE_BRANCH" "$TARGET_BRANCH" --quiet

if ! git rev-parse "origin/$FEATURE_BRANCH" &>/dev/null; then
    err "Branch 'origin/$FEATURE_BRANCH' does not exist."
    exit 1
fi
if ! git rev-parse "origin/$TARGET_BRANCH" &>/dev/null; then
    err "Branch 'origin/$TARGET_BRANCH' does not exist."
    exit 1
fi

# === Step 1: Identify parent commit of feature branch ===
FEATURE_TIP=$(git rev-parse "origin/$FEATURE_BRANCH")
FEATURE_PARENT=$(git rev-parse "origin/$FEATURE_BRANCH^")
TARGET_TIP=$(git rev-parse "origin/$TARGET_BRANCH")
MERGE_BASE=$(git merge-base "origin/$FEATURE_BRANCH" "origin/$TARGET_BRANCH")

echo ""
info "=== Step 1: Parent commit of feature branch ==="
info "Feature branch:    $FEATURE_BRANCH"
info "Feature tip:       $(git log -1 --format='%h %s' "$FEATURE_TIP")"
info "Feature parent:    $(git log -1 --format='%h %s' "$FEATURE_PARENT")"
info "Merge-base w/ tgt: $(git log -1 --format='%h %s' "$MERGE_BASE")"
echo ""

# === Step 2: Identify unique changes of feature branch ===
info "=== Step 2: Commits on $FEATURE_BRANCH since merge-base ==="
TOTAL_AHEAD=$(git rev-list --count "$MERGE_BASE..origin/$FEATURE_BRANCH")
git log --oneline --no-merges "$MERGE_BASE..origin/$FEATURE_BRANCH" || true
info "($TOTAL_AHEAD commits total since merge-base)"
echo ""

# === Step 3: Compare with target branch ===
info "=== Step 3: Compare with $TARGET_BRANCH ==="
TARGET_AHEAD=$(git rev-list --count "$MERGE_BASE..origin/$TARGET_BRANCH")
info "Target tip:        $(git log -1 --format='%h %s' "$TARGET_TIP")"
info "Target ahead of mb: $TARGET_AHEAD commits"

# git cherry tells us which commits on FEATURE are NOT yet (by patch-id) on TARGET.
# '+' = not on target (needs cherry-pick), '-' = already there (equivalent patch).
CHERRY_OUTPUT=$(git cherry "origin/$TARGET_BRANCH" "origin/$FEATURE_BRANCH" "$MERGE_BASE" || true)

UNAPPLIED_SHAS=()
APPLIED_COUNT=0
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    sym="${line:0:1}"
    sha="${line:2}"
    if [[ "$sym" == "+" ]]; then
        UNAPPLIED_SHAS+=("$sha")
    else
        APPLIED_COUNT=$((APPLIED_COUNT + 1))
    fi
done <<< "$CHERRY_OUTPUT"

info "Already on target (by patch-id): $APPLIED_COUNT"
info "Net-new (need cherry-pick):      ${#UNAPPLIED_SHAS[@]}"
echo ""

# === Step 4: Identify commit(s) to cherry-pick ===
info "=== Step 4: Commits to cherry-pick ==="
PICK_SHAS=()

if [[ -n "$MANUAL_COMMITS" ]]; then
    # Split on commas and whitespace
    IFS=', ' read -r -a PICK_SHAS <<< "$MANUAL_COMMITS"
    info "Using manually specified commits:"
else
    PICK_SHAS=("${UNAPPLIED_SHAS[@]}")
    info "Auto-selected commits not yet on target (oldest first):"
fi

if [[ ${#PICK_SHAS[@]} -eq 0 ]]; then
    warn "No commits to cherry-pick. Feature branch is already represented on $TARGET_BRANCH."
    exit 0
fi

# Resolve and validate, preserve oldest-first order for cherry-pick.
RESOLVED_SHAS=()
for sha in "${PICK_SHAS[@]}"; do
    if ! full=$(git rev-parse --verify "$sha^{commit}" 2>/dev/null); then
        err "Invalid commit: $sha"
        exit 1
    fi
    RESOLVED_SHAS+=("$full")
done

# Order picks topologically (parents before children) so cherry-pick replays
# dependent commits in a valid order. Sorting by commit timestamp can place
# rebased/amended commits ahead of their ancestors and break the replay.
declare -A WANT_SHA=()
for sha in "${RESOLVED_SHAS[@]}"; do
    WANT_SHA["$sha"]=1
done
ORDERED_SHAS=()
while IFS= read -r sha; do
    [[ -n "${WANT_SHA[$sha]:-}" ]] && ORDERED_SHAS+=("$sha")
done < <(git rev-list --reverse --topo-order "$MERGE_BASE..origin/$FEATURE_BRANCH")
if [[ ${#ORDERED_SHAS[@]} -ne ${#RESOLVED_SHAS[@]} ]]; then
    err "Topological ordering produced ${#ORDERED_SHAS[@]} of ${#RESOLVED_SHAS[@]} requested commits."
    err "All cherry-pick targets must be reachable from origin/$FEATURE_BRANCH and newer than the merge-base."
    exit 1
fi

for sha in "${ORDERED_SHAS[@]}"; do
    echo "  $(git log -1 --format='%h %s' "$sha")"
done
echo ""

# === Approval gate (between step 4 and step 5) ===
if ! $DRY_RUN; then
    read -rp "Approve this commit selection to cherry-pick? (y/N): " APPROVE
    if [[ "$APPROVE" != "y" && "$APPROVE" != "Y" ]]; then
        log "Aborted — commit selection not approved."
        exit 0
    fi
    echo ""
fi

# === Plan summary ===
info "=== Plan ==="
info "Backup branch:     $BACKUP_BRANCH (snapshot of origin/$FEATURE_BRANCH)"
info "Cherry-pick branch: $PICK_BRANCH (off origin/$TARGET_BRANCH)"
info "Cherry-pick count: ${#ORDERED_SHAS[@]}"
info "Hard-reset $FEATURE_BRANCH locally to $PICK_BRANCH"
if $PUSH; then
    warn "Will FORCE-PUSH to origin/$FEATURE_BRANCH after reset"
else
    info "Will NOT push (use --push to force-push origin/$FEATURE_BRANCH)"
fi
echo ""

if $DRY_RUN; then
    warn "=== DRY RUN — no changes will be made ==="
    exit 0
fi

# Create backup
log "Creating backup branch: $BACKUP_BRANCH"
git branch "$BACKUP_BRANCH" "origin/$FEATURE_BRANCH"

# === Step 5: git checkout -b $PICK_BRANCH from target tip ===
log "Creating cherry-pick branch from origin/$TARGET_BRANCH..."
git checkout -b "$PICK_BRANCH" "origin/$TARGET_BRANCH" --quiet

# === Step 6: Cherry-pick commits ===
log "Cherry-picking ${#ORDERED_SHAS[@]} commit(s)..."
if ! git cherry-pick "${ORDERED_SHAS[@]}"; then
    err "Cherry-pick hit a conflict."
    err "Resolve conflicts and run 'git cherry-pick --continue', or 'git cherry-pick --abort' to bail."
    err "Backup of original feature branch is at: $BACKUP_BRANCH"
    err "After resolving, manually run:"
    err "  git branch -f $FEATURE_BRANCH $PICK_BRANCH && git checkout $FEATURE_BRANCH"
    if $PUSH; then
        err "  git push origin $FEATURE_BRANCH --force-with-lease"
    fi
    exit 1
fi

# === Step 7: Hard reset feature branch to cherry-pick branch ===
log "Hard-resetting local $FEATURE_BRANCH to $PICK_BRANCH..."
# If a local branch by this name exists, move it; otherwise create it.
if git show-ref --verify --quiet "refs/heads/$FEATURE_BRANCH"; then
    git branch -f "$FEATURE_BRANCH" "$PICK_BRANCH"
else
    git branch "$FEATURE_BRANCH" "$PICK_BRANCH"
fi
git checkout "$FEATURE_BRANCH" --quiet

if $PUSH; then
    log "Force-pushing origin/$FEATURE_BRANCH (with --force-with-lease)..."
    git push origin "$FEATURE_BRANCH" --force-with-lease
fi

echo ""
info "=== Done ==="
info "Feature branch:     $FEATURE_BRANCH (now at $(git rev-parse --short HEAD))"
info "Cherry-pick branch: $PICK_BRANCH (kept for reference)"
info "Backup branch:      $BACKUP_BRANCH"
if ! $PUSH; then
    info "When ready to publish:"
    info "  git push origin $FEATURE_BRANCH --force-with-lease"
fi
log "To delete the backup later: git branch -D $BACKUP_BRANCH"
log "To delete the cherry-pick branch later: git branch -D $PICK_BRANCH"
