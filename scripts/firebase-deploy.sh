#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

BRANCH=$(git -C "$ROOT_DIR" rev-parse --abbrev-ref HEAD)

if [ "$BRANCH" = "master" ]; then
  ENV_FILE="$ROOT_DIR/.env.production"
  FLAVOR="production"
  HOSTING_TARGET="production"
elif [ "$BRANCH" = "staging" ]; then
  ENV_FILE="$ROOT_DIR/.env.staging"
  FLAVOR="staging"
  HOSTING_TARGET="staging"
else
  echo "Error: unsupported branch '$BRANCH'. Must be 'master' or 'staging'." >&2
  exit 1
fi

if [ ! -f "$ENV_FILE" ]; then
  echo "Error: env file not found: $ENV_FILE" >&2
  exit 1
fi

GOOGLE_MAPS_API_KEY=$(grep -E '^GOOGLE_MAPS_API_KEY=' "$ENV_FILE" | cut -d '=' -f2)

if [ -z "$GOOGLE_MAPS_API_KEY" ]; then
  echo "Error: GOOGLE_MAPS_API_KEY not found in $ENV_FILE" >&2
  exit 1
fi

GOOGLE_MAPS_MAP_ID=$(grep -E '^GOOGLE_MAPS_MAP_ID=' "$ENV_FILE" | cut -d '=' -f2)

if [ -z "$GOOGLE_MAPS_MAP_ID" ]; then
  echo "Error: GOOGLE_MAPS_MAP_ID not found in $ENV_FILE" >&2
  exit 1
fi

echo "Branch: $BRANCH"
echo "Env file: $ENV_FILE"
echo "Building Flutter web..."

cd "$ROOT_DIR"
# --dart-define=FLAVOR is required so main.dart loads the correct .env file at
# runtime (e.g. .env.production). Without it FLAVOR defaults to 'development'
# and the app uses localhost:3000 as the API base URL.
docker compose exec web flutter build web --release --dart-define=FLAVOR=$FLAVOR

echo "Injecting Google Maps API key and Map ID into build output..."
sed -i "s/__GOOGLE_MAPS_API_KEY__/$GOOGLE_MAPS_API_KEY/g" build/web/index.html
sed -i "s/__GOOGLE_MAPS_MAP_ID__/$GOOGLE_MAPS_MAP_ID/g" build/web/index.html

echo "Deploying to Firebase Hosting ($HOSTING_TARGET)..."
npx -y firebase-tools@latest deploy --only hosting:$HOSTING_TARGET

echo "Deploy complete."
