#!/usr/bin/env bash
# Install an MPC controller script (.ini/.lua pair) on a standalone MPC (MPC OS 3.11+) over SSH.
#
# What it does:
#   1. Syntax-checks the .lua with luac 5.4, when one is on the PATH.
#   2. Copies the pair into the official user script folder on internal storage,
#      "<internal storage>/MPC Documents/Devices/Akai", and verifies the copy.
#   3. Warns about a second script of the same name (MPC loads only one of them, in no defined
#      order) and when the Unverified Controller Scripts enhancement looks switched off.
#
# No checksum is needed: MPC 3.11 ignores it while that enhancement is on. The install survives
# reboots; the read-only rootfs is not touched. (MPC 3.10.x needs the signed, RAM-overlay
# version of this script: see git commit afd09a9.)
#
# Prereqs on the device: developer-mode SSH on (Prefs > Info: tap version x3, serial x2,
# firmware x1), root login, no password.
#
# To load the new version: Prefs > Enhancements, switch UNVERIFIED CONTROLLER SCRIPTS off and on.
# The open project is kept.
#
# Usage:
#   ./deploy.sh                       # install apc64Session
#   ./deploy.sh --restart             # ... then restart the MPC app (drops the open project!)
#   ./deploy.sh --name foo --ip 1.2.3.4
#
set -euo pipefail

NAME="apc64Session"
IP="192.168.50.158"
RESTART=0

while [ $# -gt 0 ]; do
  case "$1" in
    --name) NAME="$2"; shift 2;;
    --ip)   IP="$2"; shift 2;;
    --restart) RESTART=1; shift;;
    *) echo "unknown arg: $1" >&2; exit 2;;
  esac
done
[[ "$NAME" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] || { echo "bad script name: $NAME" >&2; exit 2; }

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LUA="$DIR/$NAME.lua"
INI="$DIR/$NAME.ini"
[ -f "$LUA" ] && [ -f "$INI" ] || { echo "missing $LUA or $INI" >&2; exit 1; }

remote() { ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "root@$IP" "$@"; }

# 1. syntax check
LUAC="$(command -v luac5.4 || true)"
if [ -n "$LUAC" ]; then "$LUAC" -p "$LUA"; else echo "note: no luac5.4 here, syntax check skipped"; fi

# 2. install: where internal storage is mounted depends on the model
DOCS="$(remote 'for d in /nvme /data/UserData /storage /sdcard /data; do
  for p in MPC Force; do [ -d "$d/$p Documents" ] && { echo "$d/$p Documents"; exit 0; }; done
done; exit 0')"
[ -n "$DOCS" ] || { echo "no 'MPC Documents' folder found on $IP" >&2; exit 1; }
DEST="$DOCS/Devices/Akai"
remote "mkdir -p '$DEST'"
for f in "$NAME.lua" "$NAME.ini"; do
  remote "cat > '$DEST/$f.new' && mv '$DEST/$f.new' '$DEST/$f'" < "$DIR/$f"
  want="$(sha256sum < "$DIR/$f" | cut -d' ' -f1)"
  got="$(remote "sha256sum < '$DEST/$f'" | cut -d' ' -f1)"
  [ "$want" = "$got" ] || { echo "copy of $f does not match" >&2; exit 1; }
done
remote sync
echo "installed $NAME in $IP:$DEST"

# 3. checks
OTHER="$(remote "find '$DOCS/Devices' -name '$NAME.lua' ! -path '$DEST/$NAME.lua'")"
[ -z "$OTHER" ] || printf 'WARNING: another %s exists; remove it, or MPC may load that one:\n%s\n' "$NAME" "$OTHER"
if ! remote "grep -q 'UnverifiedControllerScripts\" val=\"1\"' /data/Settings/MPC/MPC.settings"; then
  echo "NOTE: the Unverified Controller Scripts enhancement looks off (the saved setting can lag)."
fi

if [ "$RESTART" = 1 ]; then
  echo "restarting the MPC app (acvs): the open project is dropped..."
  remote "systemctl restart acvs"
else
  echo "to load it: Prefs > Enhancements > UNVERIFIED CONTROLLER SCRIPTS off, then on."
fi
