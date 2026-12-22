#!/bin/bash
# Copyright (C) 2026 Martin Hartenberger
# SPDX-License-Identifier: GPL-3.0-only
#
# Usage: flash.sh <firmware.bin> [host]   (default host: wattvibe)
# Flashes a Tasmota firmware through the lamp's safeboot partition.
# BLE is switched off first (SetOption115 0), then the lamp is sent to safeboot before the restart
# that SetOption115 0 schedules. After the flash, autoexec.be switches BLE back on. A lamp that is
# in safeboot already gets the upload directly.
FW="$1"
HOST="${2:-wattvibe}"
CURL="curl -s --connect-timeout 5 --max-time 10"

if [ ! -f "$FW" ]; then
  echo "Usage: $0 <firmware.bin> [host]"
  exit 1
fi

status=$($CURL "http://$HOST/cm?cmnd=Status%202")
if ! echo "$status" | grep -q "StatusFWR"; then
  echo "The lamp is not reachable at $HOST."
  exit 1
fi

# A lamp already in safeboot gets the upload directly: SetOption115 0 restarts safeboot too,
# which breaks off the upload.
if echo "$status" | grep -q "safeboot"; then
  echo "The lamp is in safeboot."
else
  echo "Switching BLE off and the lamp to safeboot..."
  $CURL "http://$HOST/cm?cmnd=SetOption115%200" > /dev/null
  $CURL "http://$HOST/u4?u4=fct&api=" > /dev/null

  echo "Waiting for safeboot..."
  for i in $(seq 1 60); do
    answer=$($CURL "http://$HOST/u4?u4=fct&api=")
    [ "$answer" = "true" ] && break
    sleep 2
  done
  if [ "$answer" != "true" ]; then
    echo "The lamp did not come up in safeboot within 2 minutes. Power-cycle it and run the script again."
    exit 1
  fi
fi

SIZE=$(stat -c %s "$FW")
echo "Uploading $(basename "$FW") ($SIZE bytes)..."
result=$(curl -s --connect-timeout 5 --max-time 300 -H "Expect:" -F "u2=@$FW" "http://$HOST/u2?fsz=$SIZE")
if ! echo "$result" | grep -q "Successful"; then
  echo "Upload failed:"
  echo "$result" | sed -e 's/<[^>]*>/ /g' | tr -s ' ' | grep -i -o "upload.\{0,120\}" | head -3
  exit 1
fi

echo "Done. The lamp restarts with the new firmware and is reachable at http://$HOST after ~20s."
