#!/usr/bin/env bash
# Creates a disk and profile for a new instance and boots it from an installer ISO.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: vm install [options] <new> [iso]

Creates a disk and profile, then boots the installer in a display window.
[iso] is a path or a file name in iso/. It can be omitted if iso/ holds only one.

Options:
  --size <size>   Disk size (default 20G)
  --ram <MB>      Memory in MB (default 2048)
  --cpus <n>      Number of CPUs (default 2)
  --user <name>   SSH user you will create in the installer (default: your user)
EOF
}

caller_dir="$PWD"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
unset MAKEFLAGS MAKELEVEL MFLAGS
. scripts/lib.sh

size=20G ram=2048 cpus=2 user="$USER"
args=()
while (($# > 0)); do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --size | --ram | --cpus | --user)
      [[ -n "${2:-}" ]] || die "$1 needs a value"
      case "$1" in
        --size) size="$2" ;;
        --ram) ram="$2" ;;
        --cpus) cpus="$2" ;;
        --user) user="$2" ;;
      esac
      shift
      ;;
    -*) die "Unknown option: $1" ;;
    *) args+=("$1") ;;
  esac
  shift
done

if ((${#args[@]} < 1 || ${#args[@]} > 2)); then
  usage >&2
  exit 1
fi
NEW="${args[0]}"
iso="${args[1]:-}"

[[ "$size" =~ ^[1-9][0-9]*[MGT]$ ]] || die "Invalid --size: $size (for example 20G)"
[[ "$ram" =~ ^[1-9][0-9]*$ ]] || die "Invalid --ram: $ram (a number of MB)"
[[ "$cpus" =~ ^[1-9][0-9]*$ ]] || die "Invalid --cpus: $cpus"
[[ "$user" =~ ^[A-Za-z_][A-Za-z0-9._-]*$ ]] || die "Invalid --user: $user"

# Find the ISO
if [[ -z "$iso" ]]; then
  shopt -s nullglob
  isos=(iso/*.iso)
  shopt -u nullglob
  ((${#isos[@]} > 0)) || die "No ISO found. Put one in iso/ or pass its path."
  if ((${#isos[@]} > 1)); then
    echo "Several ISOs found. Pick one with: vm install $NEW <iso>" >&2
    printf '  %s\n' "${isos[@]#iso/}" >&2
    exit 1
  fi
  iso="$PWD/${isos[0]}"
elif [[ "$iso" == /* && -f "$iso" ]]; then
  :
elif [[ -f "$caller_dir/$iso" ]]; then
  iso="$caller_dir/$iso"
elif [[ -f "iso/$iso" ]]; then
  iso="$PWD/iso/$iso"
else
  die "ISO not found: $iso"
fi

check_new_name "$NEW"
read_profiles "$NEW"
command -v qemu-system-x86_64 >/dev/null || die "qemu-system-x86_64 not installed"
[[ -e /dev/kvm ]] || die "KVM unavailable (/dev/kvm not found)"

ssh_port="$(next_port 2221)"
used_ports+="$ssh_port "
http_port="$(next_port 8079)"

"${QEMU_IMG:-qemu-img}" create -q -f qcow2 "disks/$NEW.qcow2" "$size"
cat >"instances/$NEW.mk" <<EOF
VM_NAME          := $NEW
DISK             := disks/$NEW.qcow2
RAM              := $ram
CPUS             := $cpus
DEFAULT_SSH_USER := $user
SSH_PORT         := $ssh_port
HTTP_PORT        := $http_port
NETWORK_MODEL    := virtio-net-pci
EOF

echo "Created instance: $NEW"
echo "  Profile  instances/$NEW.mk ($ram MB RAM, $cpus CPUs, SSH user $user)"
echo "  Disk     disks/$NEW.qcow2 ($size)"
echo "  Ports    SSH $ssh_port, HTTP $http_port"
echo "  ISO      $iso"

retry="make -C '$PWD' display INSTANCE=$NEW ISO='$iso'"
make --no-print-directory display INSTANCE="$NEW" ISO="$iso" SSH_USER="$user"

# display starts QEMU in the background, so confirm that it stayed up
sleep 2
if [[ ! -f "run/$NEW.pid" ]] || ! kill -0 "$(cat "run/$NEW.pid")" 2>/dev/null; then
  echo "QEMU did not start. The instance was kept; try again with:" >&2
  echo "  $retry" >&2
  exit 1
fi

echo "Installer started. Include the SSH server in the install, or vm console will not work."
echo "After the installer reboots, the VM starts from its disk."
echo "To cancel, close the window (vm stop rarely works in an installer)."
echo "To boot the installer again later: $retry"
