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

die() {
  echo "$1" >&2
  exit 1
}

PROFILE="instances/${SOURCE}.mk"
PIDFILE="run/${VM_NAME}.pid"
NEW_PROFILE="instances/${NEW}.mk"
NEW_DISK="disks/${NEW}.qcow2"

[[ -n "$SOURCE" ]] || die "No default instance set. Run: vm clone <source> <new>"
[[ "$SOURCE" != */* && -f "$PROFILE" ]] || die "Instance not found: $SOURCE"
[[ "$NEW" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
  die "Invalid name: '$NEW' (use letters, digits, '.', '_' and '-')"
[[ ! -e "$NEW_PROFILE" ]] || die "Instance already exists: $NEW"
[[ ! -e "$NEW_DISK" ]] || die "Disk already exists: $NEW_DISK"
[[ -n "$DISK" && -f "$DISK" ]] || die "Disk not found: ${DISK:-(none)}"

if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  die "$VM_NAME is running. Stop it first with: vm stop $SOURCE"
fi

# Collect the names and ports every profile already uses, evaluated by make
used_ports=" "
src_ssh="" src_http=""
for f in instances/*.mk; do
  values="$(printf 'include %s\nprint:\n\t@echo "$(VM_NAME)|$(SSH_PORT)|$(HTTP_PORT)"\n' "$f" |
    make -s -f - print)" || die "Cannot read $f. Nothing cloned."
  IFS='|' read -r name ssh http <<<"$values"
  [[ "$name" != "$NEW" ]] || die "VM_NAME '$NEW' is already used by $f"
  used_ports+="$ssh $http "
  if [[ "$f" == "$PROFILE" ]]; then
    src_ssh="$ssh" src_http="$http"
  fi
done

# Next port after $1 that no profile claims and nothing is listening on
next_port() {
  local port=$(($1 + 1))
  while [[ "$used_ports" == *" $port "* ]] ||
    (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; do
    port=$((port + 1))
  done
  echo "$port"
}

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
