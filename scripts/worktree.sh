#!/bin/bash

# Create a selection menu from `git branch` output using read and select

ISSUE_NUM=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --issue)
            ISSUE_NUM="$2"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

create_branch_from_issue() {
    local issue_num="$1"
    BRANCH=""

    local base_candidates=("main" "staging")
    local rb name
    while IFS= read -r rb; do
        name="${rb#origin/}"
        if [[ "$name" =~ ^release/v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            base_candidates+=("$name")
        fi
    done < <(git branch --remote --format='%(refname:short)' | grep -v '/HEAD$')

    local default_branch
    default_branch=$(git branch --show-current)

    echo "Select a base branch:"
    local i
    for i in "${!base_candidates[@]}"; do
        echo "  $((i + 1))) ${base_candidates[$i]}"
    done
    local base_input base_branch prompt
    if [ -n "$default_branch" ]; then
        prompt="#? [${default_branch}] "
    else
        prompt="#? "
    fi
    while true; do
        read -rp "$prompt" base_input
        if [ -z "$base_input" ] && [ -n "$default_branch" ]; then
            base_branch="$default_branch"
            break
        fi
        if [[ "$base_input" =~ ^[0-9]+$ ]] && (( base_input >= 1 && base_input <= ${#base_candidates[@]} )); then
            base_branch="${base_candidates[$((base_input - 1))]}"
            break
        fi
        echo "Invalid selection. Please try again."
    done

    gh issue develop "$issue_num" --base "$base_branch"
    git fetch --prune
    local all_branches b
    all_branches=$(git branch --remote --format='%(refname:short)' | grep -v '/HEAD$' | grep -vx 'origin')
    for b in $all_branches; do
        name="${b#*/}"
        if [[ "$name" == "$issue_num-"* ]]; then
            BRANCH="$b"
            return 0
        fi
    done
    echo "Error: Could not find branch for issue #$issue_num after gh issue develop." >&2
    return 1
}

git fetch --prune
gh poi

LOCAL_BRANCHES=$(git branch --format='%(refname:short)' | grep -vE '^(main|master)$')
REMOTE_BRANCHES=$(git branch --remote --format='%(refname:short)' | grep -v '/HEAD$' | grep -vE '/(main|master)$' | grep -vx 'origin')
# Filter out remote branches that already exist locally
BRANCHES="$LOCAL_BRANCHES"
for rb in $REMOTE_BRANCHES; do
    local_name="${rb#*/}"
    if ! echo "$LOCAL_BRANCHES" | grep -qx "$local_name"; then
        BRANCHES="$BRANCHES"$'\n'"$rb"
    fi
done

# Store branches in an array for indexed access
mapfile -t BRANCH_LIST <<< "$BRANCHES"

# Filter out empty entries (from empty $BRANCHES)
BRANCH_LIST=("${BRANCH_LIST[@]/#/}")
BRANCH_LIST=($(printf '%s\n' "${BRANCH_LIST[@]}" | sed '/^$/d'))

if [ -n "$ISSUE_NUM" ]; then
    # --issue mode: validate issue exists
    if ! gh issue view "$ISSUE_NUM" --json number >/dev/null 2>&1; then
        echo "Error: Issue #$ISSUE_NUM does not exist." >&2
        exit 1
    fi

    # Check if a branch prefixed with the issue number already exists
    MATCH=""
    for b in "${BRANCH_LIST[@]}"; do
        name="${b#*/}"  # strip origin/ if present
        if [[ "$name" == "$ISSUE_NUM-"* ]]; then
            MATCH="$b"
            break
        fi
    done

    if [ -n "$MATCH" ]; then
        echo "Found existing branch for issue #$ISSUE_NUM: $MATCH"
        BRANCH="$MATCH"
    else
        echo "No branch found for issue #$ISSUE_NUM. Creating one via gh issue develop..."
        if ! create_branch_from_issue "$ISSUE_NUM"; then
            exit 1
        fi
    fi
else
    # Interactive mode
    if [ ${#BRANCH_LIST[@]} -eq 0 ]; then
        echo "No eligible branches found (main/staging/release are excluded)."
        echo "Create a feature branch first, e.g.: git checkout -b my-feature"
        exit 1
    fi

    echo "Select a branch to create a worktree for:"
    printf "\n  %-8s %-10s %s\n" "List #" "Issue #" "Branch Name"
    printf "  %-8s %-10s %s\n" "------" "--------" "-----------"
    for i in "${!BRANCH_LIST[@]}"; do
        branch="${BRANCH_LIST[$i]}"
        name="${branch#origin/}"  # strip origin/ prefix if present
        issue=""
        if [[ "$name" =~ ^([0-9]+)- ]]; then
            issue="${BASH_REMATCH[1]}"
        fi
        printf "  %-8s %-10s %s\n" "$((i + 1))" "${issue:--}" "$branch"
    done
    echo

    while true; do
        read -rp "#? " INPUT
        # Try as list number first
        if [[ "$INPUT" =~ ^[0-9]+$ ]] && (( INPUT >= 1 && INPUT <= ${#BRANCH_LIST[@]} )); then
            BRANCH="${BRANCH_LIST[$((INPUT - 1))]}"
            break
        fi
        # Try as issue number prefix
        if [[ "$INPUT" =~ ^[0-9]+$ ]]; then
            MATCH=""
            for b in "${BRANCH_LIST[@]}"; do
                name="${b#*/}"  # strip origin/ if present
                if [[ "$name" == "$INPUT-"* ]]; then
                    MATCH="$b"
                    break
                fi
            done
            if [ -n "$MATCH" ]; then
                BRANCH="$MATCH"
                break
            fi
            # Issue exists on GitHub but no branch yet — create one
            if gh issue view "$INPUT" --json number >/dev/null 2>&1; then
                echo "No branch found for issue #$INPUT. Creating one via gh issue develop..."
                if create_branch_from_issue "$INPUT"; then
                    break
                fi
                exit 1
            fi
        fi
        echo "Invalid selection. Please try again."
    done
fi

if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
    echo "Creating new worktree for local branch $BRANCH..."
    git worktree add "../$BRANCH" "$BRANCH"
    WORKTREE_DIR="../$BRANCH"
    echo "Worktree created at $WORKTREE_DIR."
elif git show-ref --verify --quiet "refs/remotes/$BRANCH"; then
    LOCAL_BRANCH="${BRANCH#*/}"
    WORKTREE_DIR="../$LOCAL_BRANCH"
    if git show-ref --verify --quiet "refs/heads/$LOCAL_BRANCH"; then
        echo "Creating new worktree for existing local branch $LOCAL_BRANCH (tracking $BRANCH)..."
        git worktree add "$WORKTREE_DIR" "$LOCAL_BRANCH"
    else
        echo "Creating new worktree for remote branch $BRANCH (local: $LOCAL_BRANCH)..."
        git worktree add -b "$LOCAL_BRANCH" "$WORKTREE_DIR" "$BRANCH"
    fi
    echo "Worktree created at $WORKTREE_DIR."
else
    echo "Branch not found locally or on remotes: $BRANCH"
    exit 1
fi

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
CLAUDE_SETTINGS="$REPO_ROOT/.claude/settings.local.json"
ENV_SOURCE="$REPO_ROOT/.env"
ENV_LOCAL_SOURCE="$REPO_ROOT/.env.local"
ENV_DEV_SOURCE="$REPO_ROOT/.env.development"
ENV_STAGING_SOURCE="$REPO_ROOT/../frontend/.env.staging"
ENV_PRODUCTION_SOURCE="$REPO_ROOT/../frontend/.env.production"

if ! WORKTREE_ABS=$(cd "$WORKTREE_DIR" && pwd); then
    echo "Failed to resolve absolute path for worktree directory: $WORKTREE_DIR" >&2
    exit 1
fi

if [ -f "$CLAUDE_SETTINGS" ]; then
    mkdir -p "$WORKTREE_ABS/.claude"
    cp "$CLAUDE_SETTINGS" "$WORKTREE_ABS/.claude/settings.local.json"
    echo "Copied Claude Code settings to worktree."
fi

tmux new-window -c "$WORKTREE_ABS" "cd '$WORKTREE_ABS' && if [ -f '$ENV_SOURCE' ] && [ ! -e .env ]; then ln -s '$ENV_SOURCE' .env; fi && [ -f '$ENV_LOCAL_SOURCE' ] && [ ! -e .env.local ] && ln -s '$ENV_LOCAL_SOURCE' .env.local; [ -f '$ENV_DEV_SOURCE' ] && [ ! -e .env.development ] && ln -s '$ENV_DEV_SOURCE' .env.development; [ -f '$ENV_STAGING_SOURCE' ] && [ ! -e .env.staging ] && ln -s '$ENV_STAGING_SOURCE' .env.staging; [ -f '$ENV_PRODUCTION_SOURCE' ] && [ ! -e .env.production ] && ln -s '$ENV_PRODUCTION_SOURCE' .env.production; make issue-fetch; exec $SHELL"
