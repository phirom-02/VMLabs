#!/usr/bin/env bash
# Usage: clone.sh <source> <new> <vm_name> <disk>
# Copies an instance's profile and disk under a new name, with unused host ports.
set -euo pipefail

SOURCE="$1"
NEW="$2"
VM_NAME="${3:-$SOURCE}"
DISK="${4:-}"
QEMU_IMG="${QEMU_IMG:-qemu-img}"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
unset MAKEFLAGS MAKELEVEL MFLAGS

. scripts/lib.sh

PROFILE="instances/${SOURCE}.mk"
PIDFILE="run/${VM_NAME}.pid"
NEW_PROFILE="instances/${NEW}.mk"
NEW_DISK="disks/${NEW}.qcow2"

[[ -n "$SOURCE" ]] || die "No default instance set. Run: vm clone <source> <new>"
[[ "$SOURCE" != */* && -f "$PROFILE" ]] || die "Instance not found: $SOURCE"
check_new_name "$NEW"
[[ -n "$DISK" && -f "$DISK" ]] || die "Disk not found: ${DISK:-(none)}"

if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  die "$VM_NAME is running. Stop it first with: vm stop $SOURCE"
fi

read_profiles "$NEW" "$PROFILE"

ssh_port="$(next_port "${src_ssh:-2221}")"
used_ports+="$ssh_port "
http_port="$(next_port "${src_http:-8079}")"

# Build under temporary names so an interrupted clone leaves nothing half-made
TMP_DISK="disks/.${NEW}.partial.qcow2"
TMP_PROFILE="instances/.${NEW}.partial.mk"
trap 'rm -f -- "$TMP_DISK" "$TMP_PROFILE"' EXIT
trap 'exit 130' INT TERM

set_var() {
  if grep -qE "^$1[[:space:]]*[:?]?=" "$TMP_PROFILE"; then
    sed -i -E "s|^($1[[:space:]]*[:?]?=[[:space:]]*).*|\1$2|" "$TMP_PROFILE"
  else
    printf '\n%s := %s\n' "$1" "$2" >>"$TMP_PROFILE"
  fi
}

cp -- "$PROFILE" "$TMP_PROFILE"
set_var VM_NAME "$NEW"
set_var DISK "$NEW_DISK"
set_var SSH_PORT "$ssh_port"
set_var HTTP_PORT "$http_port"

echo "Cloning $SOURCE to $NEW..."
"$QEMU_IMG" convert -p -O qcow2 "$DISK" "$TMP_DISK"

mv -n -- "$TMP_DISK" "$NEW_DISK"
mv -n -- "$TMP_PROFILE" "$NEW_PROFILE"

echo "Created instance: $NEW"
echo "  Profile  $NEW_PROFILE"
echo "  Disk     $NEW_DISK"
echo "  Ports    SSH $ssh_port, HTTP $http_port"
echo "Start it with: vm start $NEW"
