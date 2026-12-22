#!/usr/bin/env bash
set -euo pipefail
unset ANTHROPIC_API_KEY

# Review loop: Codex reviews the task list, Claude updates it, repeat until dual approval.
#
# Prerequisites:
#   - `make fetch-issue` has been run, producing docs/ISSUE_<N>_TASKS.md
#   - `codex` and `claude` CLIs are available
#
# Usage:
#   ./scripts/pr-review-loop.sh [ISSUE_NUMBER]
#   If no issue number is provided, extracts it from the branch name.
#
# Environment overrides:
#   MAX_ROUNDS   — max review iterations (default: 5)

MAX_ROUNDS="${MAX_ROUNDS:-5}"
WORKDIR="${WORKDIR:-$(pwd)}"

cd "$WORKDIR"

# ---- Helpers ---------------------------------------------------------------

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() {
  printf '\n%b[%s]%b %s\n' "$BLUE" "$(date '+%Y-%m-%d %H:%M:%S')" "$NC" "$*"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo -e "${RED}error: required command not found: $1${NC}" >&2
    exit 1
  }
}

require_file() {
  [[ -f "$1" ]] || {
    echo -e "${RED}error: required file not found: $1${NC}" >&2
    exit 1
  }
}

extract_approval() {
  local input_file="$1"
  local first_line
  first_line="$(head -n1 "$input_file")"
  if [[ "$first_line" == "APPROVED" ]]; then
    echo "APPROVED"
  else
    echo "CHANGES_REQUESTED"
  fi
}

# ---- Resolve issue number --------------------------------------------------

ISSUE_NUMBER="${1:-}"

if [[ -z "$ISSUE_NUMBER" ]]; then
  CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
  if [[ "$CURRENT_BRANCH" =~ ^([0-9]+)- ]]; then
    ISSUE_NUMBER="${BASH_REMATCH[1]}"
    echo -e "${YELLOW}No issue number provided, using #${ISSUE_NUMBER} from branch '${CURRENT_BRANCH}'${NC}"
  else
    echo -e "${RED}Error: Issue number is required (pass as argument or use a branch prefixed with the issue number)${NC}" >&2
    exit 1
  fi
fi

TASK_LIST_PATH="docs/ISSUE_${ISSUE_NUMBER}_TASKS.md"

# ---- CLI adapters ----------------------------------------------------------
# Replace these if your local CLI syntax differs.

run_codex() {
  local prompt="$1"
  codex exec "$prompt"
}

run_claude_continue() {
  # --continue resumes the most recent session in this directory
  local prompt="$1"
  claude --continue -p "$prompt"
}

# ---- Preflight -------------------------------------------------------------

require_cmd codex
require_cmd claude
require_file "$TASK_LIST_PATH"

log "Starting review loop for $TASK_LIST_PATH (max $MAX_ROUNDS rounds)"

# ---- Main loop -------------------------------------------------------------

round=0

while (( round < MAX_ROUNDS )); do
  round=$((round + 1))
  log "Round $round / $MAX_ROUNDS"

  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' EXIT

  codex_review_out="$tmpdir/codex-review.out"
  claude_update_out="$tmpdir/claude-update.out"
  codex_recheck_out="$tmpdir/codex-recheck.out"
  claude_approve_out="$tmpdir/claude-approve.out"

  # ---- Step 1: Codex reviews the task list ---------------------------------

  CODEX_REVIEW_PROMPT="You are reviewing a task list generated from a GitHub issue.

Read this file carefully:
$TASK_LIST_PATH

Review criteria:
- completeness against likely acceptance criteria / requirements
- correctness
- missing implementation steps
- missing validation / tests
- ambiguity
- sequencing / dependency issues
- anything that would block execution

Output format:
1. First line must be exactly one of:
   APPROVED
   CHANGES_REQUESTED
2. Then provide concise rationale.
3. If changes are needed, provide a concrete patch-style checklist of edits Claude should make.

Do not rewrite the entire file unless necessary."

  log "Codex reviewing task list..."
  run_codex "$CODEX_REVIEW_PROMPT" | tee "$codex_review_out"

  CODEX_STATUS="$(extract_approval "$codex_review_out")"

  # ---- Step 2: If Codex approved, ask Claude to confirm --------------------

  if [[ "$CODEX_STATUS" == "APPROVED" ]]; then
    CLAUDE_APPROVE_PROMPT="Codex has reviewed the current task list and marked it APPROVED.

Please re-read:
$TASK_LIST_PATH

Decide whether you also approve it.

Output format:
- First line exactly APPROVED or CHANGES_REQUESTED
- If CHANGES_REQUESTED, explain exactly what must change in the task list and then apply those changes in this session.
- If APPROVED, do not modify the file."

    log "Codex approved. Asking Claude for final approval..."
    run_claude_continue "$CLAUDE_APPROVE_PROMPT" | tee "$claude_approve_out"

    CLAUDE_STATUS="$(extract_approval "$claude_approve_out")"

    if [[ "$CLAUDE_STATUS" == "APPROVED" ]]; then
      log "${GREEN}Approved by both Codex and Claude${NC}"
      rm -rf "$tmpdir"
      trap - EXIT
      exit 0
    fi

    log "Claude requested changes after Codex approval — continuing loop"
    REVIEW_FEEDBACK="$(cat "$claude_approve_out")"
  else
    log "Codex requested changes"
    REVIEW_FEEDBACK="$(cat "$codex_review_out")"
  fi

  # ---- Step 3: Claude updates the task list based on review feedback -------

  CLAUDE_UPDATE_PROMPT="You are continuing the session that generated the task list.

Re-read:
$TASK_LIST_PATH

Review feedback to address:

----- BEGIN REVIEW FEEDBACK -----
$REVIEW_FEEDBACK
----- END REVIEW FEEDBACK -----

Instructions:
- Update $TASK_LIST_PATH to address every valid point.
- Preserve good structure and avoid unnecessary churn.
- If you disagree with a point, note that explicitly and still improve the file where possible.
- After updating the file, output:
  1. First line exactly one of:
     APPROVED
     CHANGES_REQUESTED
  2. Then a short summary of what changed.
  3. Then a brief statement of any remaining concerns.

Do not create a new file. Update only:
$TASK_LIST_PATH"

  log "Sending Codex feedback to Claude for updates..."
  run_claude_continue "$CLAUDE_UPDATE_PROMPT" | tee "$claude_update_out"

  require_file "$TASK_LIST_PATH"

  # ---- Step 4: Codex re-checks the updated task list -----------------------

  CODEX_RECHECK_PROMPT="Re-read the updated file:
$TASK_LIST_PATH

This is a re-review after Claude made changes based on your previous feedback.

Output format:
1. First line exactly APPROVED or CHANGES_REQUESTED
2. Then concise rationale
3. If CHANGES_REQUESTED, provide the next smallest set of changes required for approval"

  log "Codex re-checking updated task list..."
  run_codex "$CODEX_RECHECK_PROMPT" | tee "$codex_recheck_out"

  CODEX_RECHECK_STATUS="$(extract_approval "$codex_recheck_out")"

  # ---- Step 5: If Codex approved the update, ask Claude to confirm ---------

  if [[ "$CODEX_RECHECK_STATUS" == "APPROVED" ]]; then
    CLAUDE_FINAL_PROMPT="Codex has now approved the current version of:
$TASK_LIST_PATH

Please re-read it yourself and decide whether you approve it too.

Output format:
- First line exactly APPROVED or CHANGES_REQUESTED
- If CHANGES_REQUESTED, explain what is still wrong and update the file accordingly.
- If APPROVED, do not modify the file."

    log "Codex approved update. Checking whether Claude also approves..."
    run_claude_continue "$CLAUDE_FINAL_PROMPT" | tee "$claude_approve_out"

    CLAUDE_STATUS="$(extract_approval "$claude_approve_out")"

    if [[ "$CLAUDE_STATUS" == "APPROVED" ]]; then
      log "${GREEN}Approved by both Codex and Claude${NC}"
      rm -rf "$tmpdir"
      trap - EXIT
      exit 0
    fi
  fi

  # Cleanup for next round
  rm -rf "$tmpdir"
  trap - EXIT
done

echo -e "${RED}error: reached MAX_ROUNDS=$MAX_ROUNDS without dual approval${NC}" >&2
exit 1
