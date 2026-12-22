#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

BRANCH=$(git -C "$ROOT_DIR" rev-parse --abbrev-ref HEAD)

if [ "$BRANCH" = "master" ]; then
  ENV_FILE="$ROOT_DIR/.env.production"
  FLAVOR="production"
elif [ "$BRANCH" = "staging" ]; then
  ENV_FILE="$ROOT_DIR/.env.staging"
  FLAVOR="staging"
else
  echo "Error: unsupported branch '$BRANCH'. Must be 'master' or 'staging'." >&2
  exit 1
fi

if [ ! -f "$ENV_FILE" ]; then
  echo "Error: env file not found: $ENV_FILE" >&2
  exit 1
fi

read_env() {
  grep -E "^$1=" "$ENV_FILE" | cut -d '=' -f2-
}

GOOGLE_MAPS_API_KEY=$(read_env GOOGLE_MAPS_API_KEY)
API_BASE_URL=$(read_env API_BASE_URL)
WS_URL=$(read_env WS_URL)
STRIPE_PUBLISHABLE_KEY=$(read_env STRIPE_PUBLISHABLE_KEY)

if [ -z "$GOOGLE_MAPS_API_KEY" ]; then
  echo "Error: GOOGLE_MAPS_API_KEY not found in $ENV_FILE" >&2
  exit 1
fi

if [ -z "$API_BASE_URL" ]; then
  echo "Error: API_BASE_URL not found in $ENV_FILE" >&2
  exit 1
fi

echo "Branch: $BRANCH"
echo "Env file: $ENV_FILE"

if docker compose -f "$ROOT_DIR/docker-compose.yml" ps --services --filter status=running 2>/dev/null | grep -q .; then
  echo "Flutter dev server is running. Stopping docker compose (this restores web/index.html)..."
  docker compose -f "$ROOT_DIR/docker-compose.yml" down
fi

echo "Building Flutter web (all config baked in via --dart-define)..."
cd "$ROOT_DIR"
flutter clean

DART_DEFINES="--dart-define=FLAVOR=$FLAVOR"
DART_DEFINES="$DART_DEFINES --dart-define=API_BASE_URL=$API_BASE_URL"
DART_DEFINES="$DART_DEFINES --dart-define=WS_URL=$WS_URL"
DART_DEFINES="$DART_DEFINES --dart-define=GOOGLE_MAPS_API_KEY=$GOOGLE_MAPS_API_KEY"
if [ -n "$STRIPE_PUBLISHABLE_KEY" ]; then
  DART_DEFINES="$DART_DEFINES --dart-define=STRIPE_PUBLISHABLE_KEY=$STRIPE_PUBLISHABLE_KEY"
fi

# shellcheck disable=SC2086
flutter build web --release $DART_DEFINES

echo "Injecting Google Maps API key into build output..."
sed -i "s/__GOOGLE_MAPS_API_KEY__/$GOOGLE_MAPS_API_KEY/g" build/web/index.html

echo "Deploying to Firebase Hosting..."
npx -y firebase-tools@latest deploy --only hosting

echo "Deploy complete."
