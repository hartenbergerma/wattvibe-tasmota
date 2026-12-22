#!/bin/bash
# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only
#
# Usage: deploy.sh [host]   (default: wattvibe)
# Uploads all .be, .html and .js files in this folder, then applies the WattVibe settings and restarts the lamp.
HOST="${1:-wattvibe}"
CURL="curl -s --connect-timeout 5 --max-time 10"
DIR="$(cd "$(dirname "$0")" && pwd)"

# Settings: wattvibe_settings.txt, one command per line, # starts a comment line.
SETTINGS="$(sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$DIR/wattvibe_settings.txt" | paste -sd ';' - | sed 's/;/; /g')"
HOSTNAME="$(sed -n 's/^Hostname[[:space:]]\{1,\}//p' "$DIR/wattvibe_settings.txt")"

for f in "$DIR"/*.be "$DIR"/*.html "$DIR"/*.js; do
  echo "Uploading $(basename "$f")..."
  if ! $CURL --max-time 30 -F "file=@$f" "http://$HOST/ufsu" | grep -q "Successful"; then
    echo "Upload of $(basename "$f") failed. Check that the lamp is reachable at $HOST and run the script again."
    exit 1
  fi
done
echo ""

echo "Applying settings ($SETTINGS) and restarting the lamp..."
$CURL -G "http://$HOST/cm" \
  --data-urlencode "cmnd=Backlog $SETTINGS; Restart 1" | cat
echo ""

echo "Done. The lamp will be reachable at http://$HOSTNAME after the restart (~10s)."
