#!/bin/bash

# Sync .claude/settings.local.json from the main repo to all worktrees

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
SETTINGS="$REPO_ROOT/.claude/settings.local.json"

if [ ! -f "$SETTINGS" ]; then
    echo "No settings file found at $SETTINGS"
    exit 1
fi

git worktree list --porcelain | grep '^worktree ' | cut -d' ' -f2- | while read -r wt; do
    [ "$wt" = "$REPO_ROOT" ] && continue
    mkdir -p "$wt/.claude"
    cp "$SETTINGS" "$wt/.claude/settings.local.json"
    echo "Synced to $wt"
done
