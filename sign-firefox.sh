#!/usr/bin/env bash
# Sign the Firefox extension as an unlisted AMO add-on (self-distributed .xpi).
#
# Stages firefox/ into a temp dir so the package gets the repo-root policy.json
# (background.js loads it via runtime.getURL) and leaves out the native host files,
# which run outside the browser and are installed by install.sh.
#
# Prompts for the AMO API key and secret (https://addons.mozilla.org/developers/addon/api/key/)
# without echoing them; they are passed to web-ext through the environment only, so they
# never reach shell history, the process list or disk.
#
# Output: web-ext-artifacts/<name>-<version>.xpi
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$ROOT/firefox/." "$STAGE/"
rm -f "$STAGE/native_host.py" "$STAGE/tab_share.json"
rm -rf "$STAGE/__pycache__"
# firefox/policy.json is a symlink to ../policy.json; replace it with the real file.
rm -f "$STAGE/policy.json"
cp "$ROOT/policy.json" "$STAGE/policy.json"

read -r -s -p "AMO API key (user:...): " WEB_EXT_API_KEY; echo
read -r -s -p "AMO API secret: " WEB_EXT_API_SECRET; echo
# Drop stray whitespace from pasting; a bad secret fails with "Error decoding signature".
WEB_EXT_API_KEY="${WEB_EXT_API_KEY//[[:space:]]/}"
WEB_EXT_API_SECRET="${WEB_EXT_API_SECRET//[[:space:]]/}"
if [[ "$WEB_EXT_API_KEY" != user:* ]]; then
  echo "The key should start with 'user:' (did you paste the secret into the key prompt?)" >&2
  exit 1
fi
export WEB_EXT_API_KEY WEB_EXT_API_SECRET

npx -y web-ext@latest sign \
  --channel=unlisted \
  --source-dir="$STAGE" \
  --artifacts-dir="$ROOT/web-ext-artifacts"

ls -l "$ROOT/web-ext-artifacts"
