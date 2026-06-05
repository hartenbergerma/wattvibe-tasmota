#!/bin/bash
HOST=192.168.178.30
HOSTNAME="wattvibe-test"
CURL="curl -s --connect-timeout 5 --max-time 10"

echo "Setting hostname to 'wattvibe' (reachable at http://wattvibe.local)..."
$CURL -G "http://$HOST/cm" \
  --data-urlencode "cmnd=Hostname $HOSTNAME" | cat
echo ""

echo "Enabling Bluetooth (SetOption115)..."
$CURL -G "http://$HOST/cm" \
  --data-urlencode "cmnd=SetOption115 1" | cat
echo ""

echo "Enabling mDNS (SetOption55)..."
$CURL -G "http://$HOST/cm" \
  --data-urlencode "cmnd=SetOption55 1" | cat
echo ""


echo "Restarting device (required for hostname change to take effect)..."
$CURL -G "http://$HOST/cm" \
  --data-urlencode "cmnd=Restart 1" | cat
echo ""

echo "Done. Device will be reachable at http://wattvibe.local after restart (~10s)."
