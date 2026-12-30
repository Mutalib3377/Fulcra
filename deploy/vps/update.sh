#!/usr/bin/env bash
# Start Fulcra, or update it to the latest code. Run on the server:
#   ~/fulcra/deploy/vps/update.sh
# Gets the latest code, builds the image, restarts the app (migrations run on start)
# and waits until it answers. Building takes a few minutes; the old version keeps
# running until the new one is built.
set -euo pipefail
cd "$(dirname "$0")/../.."

if [ ! -s .env ]; then
  echo "Missing .env: copy deploy/vps/env.template to .env and fill it in." >&2
  exit 1
fi

compose() { docker compose --env-file .env -f deploy/vps/compose.yml "$@"; }

echo "==> Getting the latest code"
git pull --ff-only

echo "==> Building (a few minutes)"
compose build app

echo "==> Restarting"
compose up -d

echo "==> Waiting for the app to answer"
for _ in $(seq 1 60); do
  if curl -fsS "http://127.0.0.1:3000/api/health?deep=1" >/dev/null 2>&1; then
    echo "Fulcra is running."
    docker image prune -f >/dev/null
    exit 0
  fi
  sleep 5
done
echo "The app did not answer within 5 minutes. Recent logs:" >&2
compose logs --tail=80 app >&2
exit 1
