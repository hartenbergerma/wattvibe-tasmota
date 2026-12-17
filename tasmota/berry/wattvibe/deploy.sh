#!/bin/bash
# Usage: deploy.sh [host]   (default: wattvibe)
# Uploads all .be, .html and .js files in this folder, then applies the WattVibe settings and restarts the lamp.
HOST="${1:-wattvibe}"
HOSTNAME="wattvibe"
CURL="curl -s --connect-timeout 5 --max-time 10"
DIR="$(cd "$(dirname "$0")" && pwd)"

# The firmware has the same values as defaults (user_config_override.h), but a firmware upgrade
# keeps the lamp's stored settings, so they are sent on every deploy.
#
# SaveData 0: by default Tasmota writes its settings to flash about once a second after any change,
# and the current light color is part of them: that is a flash write on every zone change while a
# trainer is connected. With SaveData 0, settings are still written on every restart (and
# WattVibe's own settings live in _persist.json, unaffected).
#
# SetOption65 0: keeps the reset by 7 quick power cycles (under ~10 s each) enabled.
#
# SetOption3 0: MQTT off.
#
# WifiConfig 4: on WiFi loss the lamp keeps retrying (as the vendor ships it). autoexec.be opens
# the setup portal itself when there is no WiFi at boot.
#
# Hostname restarts the lamp, so the settings go after the uploads, in one Backlog with the
# restart: the lamp runs all Backlog commands before it restarts.
SETTINGS="SaveData 0; SetOption65 0; SetOption3 0; WifiConfig 4; Hostname $HOSTNAME"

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
