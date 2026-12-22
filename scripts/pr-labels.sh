#!/bin/bash

# Suggest and apply suitable labels to a PR based on changed filenames.
# Usage: ./pr-labels.sh <pr-number> <diff-file-name-only> [model]

set -e
unset ANTHROPIC_API_KEY

PR_NUMBER="$1"
DIFF_FILE_NAME_ONLY="$2"
MODEL="${3:-claude}"

if [ -z "$PR_NUMBER" ] || [ -z "$DIFF_FILE_NAME_ONLY" ]; then
    echo "Usage: $0 <pr-number> <diff-file-name-only> [model]" >&2
    exit 1
fi

if [ "$MODEL" != "claude" ] && [ "$MODEL" != "codex" ]; then
    echo "❌ Error: Invalid model '$MODEL'. Use 'claude' or 'codex'." >&2
    exit 1
fi

if [ ! -f "$DIFF_FILE_NAME_ONLY" ]; then
    echo "❌ Error: diff file '$DIFF_FILE_NAME_ONLY' not found" >&2
    exit 1
fi

MODEL_CMD="$MODEL"

REPO_LABELS=$(gh label list --limit 100 --json name,description --template '{{range .}}{{.name}}: {{.description}}{{"\n"}}{{end}}' 2>/dev/null || echo "")
if [ -z "$REPO_LABELS" ]; then
    exit 0
fi

echo "🏷  Selecting labels with $MODEL..."
SUGGESTED_LABELS=$(cat "$DIFF_FILE_NAME_ONLY" | "$MODEL_CMD" -p "Available repo labels (name: description):
$REPO_LABELS

A list of changed filenames is provided via stdin.

Output ONLY a comma-separated list of 1-3 labels chosen from the available labels above that best fit the change. No explanation, no quotes, no preamble, no trailing punctuation. If no labels apply, output nothing." 2>/dev/null | tr -d '\r' | tr '\n' ',' | sed 's/,\+/,/g; s/^,//; s/,$//')

if [ -z "$SUGGESTED_LABELS" ]; then
    exit 0
fi

IFS=',' read -ra LABEL_ARRAY <<< "$SUGGESTED_LABELS"
for label in "${LABEL_ARRAY[@]}"; do
    label=$(echo "$label" | xargs)
    [ -z "$label" ] && continue
    if gh pr edit "$PR_NUMBER" --add-label "$label" >/dev/null 2>&1; then
        echo "  + $label"
    else
        echo "  ⚠ skipped (invalid or unavailable): $label"
    fi
done
