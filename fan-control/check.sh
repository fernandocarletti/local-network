#!/usr/bin/env bash
# Checks that the reviewed unifi-fan-control v1.2.2 is installed and running
# on the UniFi gateway. Run it after a firmware update, which may remove the
# service. Read-only unless --fix is given.
#
# Usage: ./check.sh         report only; exits 1 if something is wrong
#        ./check.sh --fix   also reinstall (via ./install.sh) if something is wrong
#   GATEWAY_HOST   SSH target (default: root@192.168.1.1)
set -euo pipefail

HOST="${GATEWAY_HOST:-root@192.168.1.1}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

fix=false
case "${1:-}" in
  "") ;;
  --fix) fix=true ;;
  *)
    echo "Usage: $0 [--fix]" >&2
    exit 2
    ;;
esac

expected_version=$(cat "$DIR/vendor/VERSION")
expected_sha=$(awk '$2 == "fan-control.sh" { print $1 }' "$DIR/SHA256SUMS")

status=$(
  ssh "$HOST" bash -s <<'REMOTE'
echo "active=$(systemctl is-active fan-control.service 2>/dev/null || true)"
echo "enabled=$(systemctl is-enabled fan-control.service 2>/dev/null || true)"
echo "version=$(cat /data/fan-control/VERSION 2>/dev/null || true)"
echo "sha=$(sha256sum /data/fan-control/fan-control.sh 2>/dev/null | cut -d' ' -f1)"
echo "min=$(sed -n 's/^MIN_TEMP=\([0-9]*\).*/\1/p' /data/fan-control/config 2>/dev/null)"
echo "max=$(sed -n 's/^MAX_TEMP=\([0-9]*\).*/\1/p' /data/fan-control/config 2>/dev/null)"
echo "cpu=$(ubnt-systool cputemp 2>/dev/null || true)"
for hwmon in /sys/class/hwmon/hwmon*; do
  if [[ "$(cat "$hwmon/name" 2>/dev/null)" == lm63 ]]; then
    echo "rpm=$(cat "$hwmon/fan1_input" 2>/dev/null)"
    echo "pwm=$(cat "$hwmon/pwm1" 2>/dev/null)"
  fi
done
REMOTE
)

get() {
  sed -n "s/^$1=//p" <<<"$status" | head -n 1
}

active=$(get active)
enabled=$(get enabled)
version=$(get version)
sha=$(get sha)
cpu=$(get cpu)
rpm=$(get rpm)

echo "Gateway:    $HOST"
echo "Service:    ${active:-missing} (${enabled:-not installed})"
echo "Version:    ${version:-not installed} (expected $expected_version)"
echo "Thresholds: MIN_TEMP=$(get min) MAX_TEMP=$(get max)"
echo "CPU:        ${cpu:-?} °C"
echo "Fan:        ${rpm:-?} RPM at pwm $(get pwm)"

problems=()
[[ "$active" == active ]] || problems+=("service is not running")
[[ "$enabled" == enabled ]] || problems+=("service will not start at boot")
[[ "$version" == "$expected_version" ]] || problems+=("installed version is not $expected_version")
[[ "$sha" == "$expected_sha" ]] || problems+=("installed fan-control.sh differs from the reviewed copy")

# The fan is legitimately stopped while the CPU is cool, so only a stopped fan
# on a hot CPU counts as a problem.
if [[ "$rpm" == 0 && "${cpu%%.*}" =~ ^[0-9]+$ ]] && ((${cpu%%.*} >= 70)); then
  problems+=("fan is stopped while the CPU is at $cpu °C")
fi

if ((${#problems[@]} == 0)); then
  echo "OK: fan control is installed and running."
  exit 0
fi

printf 'PROBLEM: %s\n' "${problems[@]}"
if [[ "$fix" == true ]]; then
  echo
  echo "Reinstalling..."
  exec "$DIR/install.sh"
fi
echo "Run '$0 --fix' to reinstall."
exit 1
