#!/usr/bin/env bash
# Installs the reviewed copy of unifi-fan-control v1.2.2 (upstream commit
# 1905a4e, vendored in ./vendor) on the UniFi gateway, then sets the fan
# thresholds. Safe to re-run: the upstream installer hot-updates a running
# service and never overwrites /data/fan-control/config.
#
# Usage: ./install.sh
#   GATEWAY_HOST   SSH target            (default: root@192.168.1.1)
#   FAN_MIN_TEMP   base threshold, °C    (default: 50; fan starts 5 °C above)
#   FAN_MAX_TEMP   full-speed limit, °C  (default: 75)
set -euo pipefail

HOST="${GATEWAY_HOST:-root@192.168.1.1}"
MIN_TEMP="${FAN_MIN_TEMP:-50}"
MAX_TEMP="${FAN_MAX_TEMP:-75}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE_SRC=/data/fan-control-src
FILES=(install.sh fan-control.sh uninstall.sh fan-control.service VERSION)

if ! [[ "$MIN_TEMP" =~ ^[0-9]+$ && "$MAX_TEMP" =~ ^[0-9]+$ ]] || ((MAX_TEMP <= MIN_TEMP)); then
  echo "Error: FAN_MIN_TEMP and FAN_MAX_TEMP must be whole numbers with MAX above MIN" >&2
  exit 1
fi

# Refuse to install anything but the exact files that were reviewed.
echo "Verifying vendored files against SHA256SUMS..."
(cd "$DIR/vendor" && sha256sum --check --quiet "$DIR/SHA256SUMS")

# /data survives firmware updates, so the gateway keeps its own copy too.
echo "Copying v$(cat "$DIR/vendor/VERSION") to $HOST:$REMOTE_SRC..."
ssh "$HOST" "mkdir -p $REMOTE_SRC"
scp -O -q "${FILES[@]/#/$DIR/vendor/}" "$HOST:$REMOTE_SRC/"

ssh "$HOST" bash -s -- "$REMOTE_SRC" "$MIN_TEMP" "$MAX_TEMP" <<'REMOTE'
set -euo pipefail
src=$1 min=$2 max=$3
config=/data/fan-control/config

# With its payload files beside it, the installer uses them and downloads nothing.
(cd "$src" && bash install.sh)

# The service writes its default config on first start.
for _ in $(seq 1 20); do
  [[ -f $config ]] && break
  sleep 1
done
if [[ ! -f $config ]]; then
  echo "Error: $config was not created" >&2
  exit 1
fi

if ! grep -q "^MIN_TEMP=$min[^0-9]" "$config" || ! grep -q "^MAX_TEMP=$max[^0-9]" "$config"; then
  sed -i "s/^MIN_TEMP=[0-9]*/MIN_TEMP=$min/; s/^MAX_TEMP=[0-9]*/MAX_TEMP=$max/" "$config"
  systemctl restart fan-control.service
  echo "Thresholds set: MIN_TEMP=$min MAX_TEMP=$max"
else
  echo "Thresholds already set: MIN_TEMP=$min MAX_TEMP=$max"
fi
REMOTE

echo
"$DIR/check.sh"
