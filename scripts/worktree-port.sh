#!/bin/bash
#
# Manage a port registry for git worktrees.
#
# Usage:
#   worktree-port.sh [--dir <path>]   Print the assigned port (assigns one if needed)
#   worktree-port.sh --list            List all port assignments
#   worktree-port.sh --cleanup         Remove entries for worktrees that no longer exist
#
# The registry file (.worktree-ports) lives at the main repo root.
# Ports start at 8080; the main worktree always gets 8080.

set -euo pipefail

# Resolve the main repo root (works from inside worktrees too)
GIT_COMMON_DIR="$(git rev-parse --git-common-dir 2>/dev/null)"
if [ -n "$GIT_COMMON_DIR" ] && [ "$GIT_COMMON_DIR" != ".git" ]; then
    MAIN_REPO_ROOT="$(cd "$GIT_COMMON_DIR/.." && pwd)"
else
    MAIN_REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
fi

REGISTRY="$MAIN_REPO_ROOT/.worktree-ports"
BASE_PORT=8080

touch "$REGISTRY"

resolve_dir() {
    (cd "${1:-.}" && pwd)
}

get_port() {
    local dir
    dir="$(resolve_dir "${1:-.}")"
    local port
    port=$(grep -F "$dir " "$REGISTRY" 2>/dev/null | tail -1 | awk '{print $NF}' || true)
    if [ -n "$port" ]; then
        echo "$port"
        return
    fi
    assign_port "$dir"
}

assign_port() {
    local dir="$1"
    local main_dir
    main_dir="$(resolve_dir "$MAIN_REPO_ROOT")"

    # Main worktree always gets BASE_PORT
    if [ "$dir" = "$main_dir" ]; then
        echo "$dir $BASE_PORT" >> "$REGISTRY"
        echo "$BASE_PORT"
        return
    fi

    # Find the next available port
    local used_ports
    used_ports=$(awk '{print $NF}' "$REGISTRY" 2>/dev/null | sort -n)
    local port=$((BASE_PORT + 1))
    while echo "$used_ports" | grep -qx "$port"; do
        port=$((port + 1))
    done
    echo "$dir $port" >> "$REGISTRY"
    echo "$port"
}

list_ports() {
    if [ ! -s "$REGISTRY" ]; then
        echo "No port assignments."
        return
    fi
    printf "%-6s  %s\n" "PORT" "DIRECTORY"
    printf "%-6s  %s\n" "------" "---------"
    while IFS= read -r line; do
        local dir="${line% *}"
        local port="${line##* }"
        printf "%-6s  %s\n" "$port" "$dir"
    done < "$REGISTRY"
}

cleanup() {
    if [ ! -s "$REGISTRY" ]; then
        return
    fi
    local tmp
    tmp="$(mktemp)"
    while IFS= read -r line; do
        local dir="${line% *}"
        local port="${line##* }"
        if [ -d "$dir" ] && { [ -d "$dir/.git" ] || [ -f "$dir/.git" ]; }; then
            echo "$line" >> "$tmp"
        else
            echo "Removed: $dir (port $port)" >&2
        fi
    done < "$REGISTRY"
    mv "$tmp" "$REGISTRY"
}

# --- Main ---
ACTION="get"
TARGET_DIR="."

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dir)
            TARGET_DIR="$2"
            shift 2
            ;;
        --list)
            ACTION="list"
            shift
            ;;
        --cleanup)
            ACTION="cleanup"
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

case "$ACTION" in
    get)      get_port "$TARGET_DIR" ;;
    list)     list_ports ;;
    cleanup)  cleanup ;;
esac
