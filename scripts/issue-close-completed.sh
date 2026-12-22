#!/bin/bash

# Find open GitHub issues whose linked pull requests have been merged,
# and close them.
#
# An issue is considered "completed" when at least one PR that references it
# via "fixes #N" / "closes #N" / "resolves #N" (i.e. a closing reference) has
# been merged. These are normally auto-closed by GitHub, but the link can be
# missed when PRs target non-default branches (e.g. release branches), when
# the closing keyword is added after merge, or when issues are linked
# manually via the Development sidebar.
#
# Usage: ./issue-close-completed.sh [--dry-run] [--limit N] [--repo OWNER/NAME]

set -e
unset ANTHROPIC_API_KEY

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

DRY_RUN=false
LIMIT=200
REPO=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            cat <<EOF
Usage: $0 [--dry-run] [--limit N] [--repo OWNER/NAME]

Find open issues whose linked pull requests have been merged, and close them.

Options:
  --dry-run           Print what would be closed without making changes
  --limit N           Maximum number of open issues to scan (default: 200)
  --repo OWNER/NAME   Repository to operate on (defaults to the current repo)
  -h, --help          Show this help
EOF
            exit 0
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --limit)
            LIMIT="$2"
            shift 2
            ;;
        --repo)
            REPO="$2"
            shift 2
            ;;
        *)
            echo -e "${RED}Unknown option: $1${NC}" >&2
            exit 1
            ;;
    esac
done

for tool in gh jq; do
    if ! command -v "$tool" &> /dev/null; then
        echo -e "${RED}❌ Error: ${tool} is not installed${NC}" >&2
        exit 1
    fi
done

if ! gh auth status &> /dev/null; then
    echo -e "${RED}❌ Error: Not authenticated with GitHub CLI${NC}" >&2
    echo "Run: gh auth login" >&2
    exit 1
fi

if [[ -z "$REPO" ]]; then
    REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) || {
        echo -e "${RED}❌ Error: Could not determine repository. Pass --repo OWNER/NAME.${NC}" >&2
        exit 1
    }
fi
OWNER="${REPO%/*}"
NAME="${REPO#*/}"

echo -e "${BLUE}🔍 Scanning up to ${LIMIT} open issues in ${REPO}...${NC}"
if [[ "$DRY_RUN" == "true" ]]; then
    echo -e "${YELLOW}   (dry-run: no issues will be closed)${NC}"
fi

# Pull open issues and any PRs that reference them with a closing keyword.
# `closedByPullRequestsReferences` returns even those PRs whose auto-close
# didn't fire (e.g. non-default-branch merges). GraphQL caps `first` at 100
# per page, so we paginate.
PAGE_SIZE=100
[[ "$LIMIT" -lt "$PAGE_SIZE" ]] && PAGE_SIZE="$LIMIT"

ALL_NODES="[]"
CURSOR=""
FETCHED=0
while [[ "$FETCHED" -lt "$LIMIT" ]]; do
    REMAINING=$((LIMIT - FETCHED))
    THIS_PAGE=$PAGE_SIZE
    [[ "$REMAINING" -lt "$THIS_PAGE" ]] && THIS_PAGE="$REMAINING"

    PAGE_JSON=$(gh api graphql \
        -F owner="$OWNER" -F name="$NAME" -F first="$THIS_PAGE" \
        $([[ -n "$CURSOR" ]] && echo "-F after=$CURSOR") \
        -f query='
query($owner: String!, $name: String!, $first: Int!, $after: String) {
  repository(owner: $owner, name: $name) {
    issues(states: OPEN, first: $first, after: $after, orderBy: {field: UPDATED_AT, direction: DESC}) {
      pageInfo { hasNextPage endCursor }
      nodes {
        number
        title
        url
        closedByPullRequestsReferences(first: 20, includeClosedPrs: true) {
          nodes {
            number
            state
            merged
            url
          }
        }
      }
    }
  }
}')

    PAGE_NODES=$(echo "$PAGE_JSON" | jq -c '.data.repository.issues.nodes')
    PAGE_COUNT=$(echo "$PAGE_NODES" | jq 'length')
    ALL_NODES=$(jq -s '.[0] + .[1]' <(echo "$ALL_NODES") <(echo "$PAGE_NODES"))
    FETCHED=$((FETCHED + PAGE_COUNT))

    HAS_NEXT=$(echo "$PAGE_JSON" | jq -r '.data.repository.issues.pageInfo.hasNextPage')
    if [[ "$HAS_NEXT" != "true" ]] || [[ "$PAGE_COUNT" -eq 0 ]]; then
        break
    fi
    CURSOR=$(echo "$PAGE_JSON" | jq -r '.data.repository.issues.pageInfo.endCursor')
done

# Emit one TSV row per issue with at least one merged closing PR.
# Format: <issue#> \t <merged_pr_csv> \t <title>
CANDIDATES=$(echo "$ALL_NODES" | jq -r '
  .[]
  | . as $i
  | ($i.closedByPullRequestsReferences.nodes | map(select(.merged == true))) as $merged
  | select($merged | length > 0)
  | [
      ($i.number | tostring),
      ($merged | map("#" + (.number | tostring)) | join(",")),
      $i.title
    ]
  | @tsv
')

if [[ -z "$CANDIDATES" ]]; then
    echo -e "${GREEN}✅ No open issues with merged linked PRs found.${NC}"
    exit 0
fi

CLOSED=0
FAILED=0
TOTAL=$(echo "$CANDIDATES" | wc -l | tr -d ' ')

echo -e "${BLUE}Found ${TOTAL} issue(s) to close:${NC}"
echo ""

while IFS=$'\t' read -r NUMBER MERGED_PRS TITLE; do
    [[ -z "$NUMBER" ]] && continue
    echo -e "${GREEN}✓ #${NUMBER}${NC} ${TITLE}"
    echo -e "    merged PRs: ${MERGED_PRS}"
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "    ${YELLOW}[dry-run] would close${NC}"
        continue
    fi
    if gh issue close "$NUMBER" --repo "$REPO" \
        --comment "Closing: linked pull request(s) ${MERGED_PRS} have been merged." \
        > /dev/null 2>&1; then
        CLOSED=$((CLOSED + 1))
    else
        echo -e "    ${RED}✗ failed to close${NC}"
        FAILED=$((FAILED + 1))
    fi
done <<< "$CANDIDATES"

echo ""
if [[ "$DRY_RUN" == "true" ]]; then
    echo -e "${BLUE}Dry-run complete. ${TOTAL} issue(s) would be closed.${NC}"
else
    echo -e "${BLUE}Done. Closed ${CLOSED}/${TOTAL} issue(s).${NC}"
    if [[ "$FAILED" -gt 0 ]]; then
        echo -e "${RED}${FAILED} failure(s) — see output above.${NC}"
        exit 1
    fi
fi
