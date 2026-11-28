#!/bin/bash
# Shows how many calls were started and answered each day over the last
# 30 days, voice and video apart (counts only; see src/stats.js).
#
#   ./check-stats.sh          readable table
#   ./check-stats.sh --json   the raw JSON
#
# Uses $ADMIN_TOKEN if it's set, otherwise asks for it (nothing you type
# is shown). Set $PICTURE_HOST to check a different deployment.
set -euo pipefail
cd "$(dirname "$0")"
export PATH=/opt/homebrew/bin:$PATH

HOST="${PICTURE_HOST:-https://share.ircage.com}"
TOKEN="${ADMIN_TOKEN:-}"
if [ -z "$TOKEN" ]; then
  read -r -s -p "Admin token (from your password manager), then Return: " TOKEN
  echo
fi
TOKEN=$(printf '%s' "$TOKEN" | tr -d '[:space:]')
if [ -z "$TOKEN" ]; then
  echo "No token given." >&2
  exit 1
fi

# The token goes in a header read from stdin, so it never shows up in the
# process list.
BODY=$(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" |
  curl -s --fail-with-body --config - "$HOST/admin/stats") || {
  echo "Couldn't get the statistics: ${BODY:-no answer from $HOST}" >&2
  if printf '%s' "${BODY:-}" | grep -q 'Not allowed'; then
    echo "That token doesn't match the server's ADMIN_TOKEN." >&2
  fi
  exit 1
}

if [ "${1:-}" = "--json" ]; then
  printf '%s\n' "$BODY"
else
  printf '%s' "$BODY" | node tools/format-stats.js
fi
