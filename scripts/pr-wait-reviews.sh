#!/usr/bin/env bash

spinner() {
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local duration=$1
  local end=$((SECONDS + duration))
  local i=0
  while [ $SECONDS -lt $end ]; do
    printf "\r  ${frames[$((i % ${#frames[@]}))]} Waiting for reviews... %ds remaining " "$((end - SECONDS))"
    i=$((i + 1))
    sleep 0.1
  done
  printf "\r\033[K"
}

while true; do
  if ! reviews=$(gh pr view --json reviews -q '[.reviews[] | select(.body | startswith("Copilot encountered an error") | not)] | length'); then
    echo "Error: 'gh pr view' failed. Ensure gh is installed, authenticated, and the current branch has an open PR." >&2
    exit 1
  fi
  if [ "$reviews" -gt 0 ] 2>/dev/null; then
    echo "Reviews found! ($reviews review(s))"
    make pr-fetch-comments
    break
  fi
  echo "No reviews yet."
  spinner 30
done
