#!/usr/bin/env bash
# Usage: remove.sh <instance> <vm_name> <disk>   (KEEP_DISK=1 keeps the disk image)
# Removes an instance's profile, disk image, and runtime state. Backups are kept.
set -euo pipefail

INSTANCE="$1"
VM_NAME="${2:-$INSTANCE}"
DISK="${3:-}"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
unset MAKEFLAGS MAKELEVEL MFLAGS

PROFILE="instances/${INSTANCE}.mk"
PIDFILE="run/${VM_NAME}.pid"

if [[ -z "$INSTANCE" || "$INSTANCE" == */* || ! -f "$PROFILE" ]]; then
  echo "Instance not found: $INSTANCE" >&2
  exit 1
fi

if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  echo "$VM_NAME is running. Stop it first with: vm stop $INSTANCE" >&2
  exit 1
fi

# Evaluate a profile's DISK the way make does
profile_disk() {
  printf 'include %s\nprint:\n\t@echo "$(DISK)"\n' "$1" | make -s -f - print
}

# Decide whether the disk can go, or why it has to stay
keep_reason=""
if [[ -z "$DISK" || ! -f "$DISK" ]]; then
  keep_reason="not found"
elif [[ "${KEEP_DISK:-0}" == "1" ]]; then
  keep_reason="kept, --keep-disk"
elif [[ "$(realpath "$DISK")" != "$(realpath disks)"/* ]]; then
  keep_reason="kept, outside disks/"
else
  for other in instances/*.mk; do
    [[ "$other" == "$PROFILE" ]] && continue
    if ! other_disk="$(profile_disk "$other")"; then
      echo "Cannot read $other to check whether it shares the disk. Nothing removed." >&2
      exit 1
    fi
    if [[ -n "$other_disk" && "$(realpath -m "$other_disk")" == "$(realpath "$DISK")" ]]; then
      keep_reason="kept, also used by $(basename "$other" .mk)"
      break
    fi
  done
fi

echo "This will permanently remove:"
echo "  Profile  $PROFILE"
if [[ -z "$keep_reason" ]]; then
  echo "  Disk     $DISK ($(du -h "$DISK" | cut -f1))"
else
  echo "Disk ${DISK:-(none)}: $keep_reason"
fi
echo "Backups are not touched."

printf "Type '%s' to confirm: " "$INSTANCE"
read -r answer || answer=""
if [[ "$answer" != "$INSTANCE" ]]; then
  echo "Cancelled. Nothing removed."
  exit 1
fi

# Disk first: if this fails, the profile is still there to retry with
if [[ -z "$keep_reason" ]]; then
  rm -f -- "$DISK"
fi
rm -f -- "$PIDFILE" "run/${VM_NAME}.user" "run/${VM_NAME}.stopping" \
  "run/${VM_NAME}.monitor" "$PROFILE"
echo "Removed instance: $INSTANCE"

if [[ -f .default && "$(cat .default)" == "$INSTANCE" ]]; then
  rm -f -- .default
  echo "It was the default. Set a new one with: vm use <instance>"
fi
