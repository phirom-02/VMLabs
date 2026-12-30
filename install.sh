#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
START_MARK="# >>> VMLabs >>>"
END_MARK="# <<< VMLabs <<<"

usage() {
  cat <<'EOF'
Usage: ./install.sh [--shell bash|zsh|both]

Sets up VMLabs and loads the vm command in your shell.
Without --shell, your login shell ($SHELL) is used.
EOF
}

TARGET=""
while (($# > 0)); do
  case "$1" in
    --shell)
      TARGET="${2:-}"
      [[ "$TARGET" =~ ^(bash|zsh|both)$ ]] || {
        echo "--shell must be bash, zsh or both" >&2
        exit 1
      }
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

if [[ -z "$TARGET" ]]; then
  TARGET="$(basename "${SHELL:-unknown}")"
  if [[ "$TARGET" != "bash" && "$TARGET" != "zsh" ]]; then
    echo "Your login shell ($TARGET) is not supported. Choose one with: ./install.sh --shell bash|zsh|both" >&2
    exit 1
  fi
fi

echo "Installing VMLabs from ${PROJECT_DIR}..."

mkdir -p "${PROJECT_DIR}/disks" \
  "${PROJECT_DIR}/iso" \
  "${PROJECT_DIR}/run" \
  "${PROJECT_DIR}/backups" \
  "${PROJECT_DIR}/instances"

shopt -s nullglob
for script in "${PROJECT_DIR}"/scripts/*.sh; do
  chmod +x "$script"
done
shopt -u nullglob

# Dependency check
MISSING=()
for cmd in qemu-system-x86_64 qemu-img make ssh socat; do
  command -v "$cmd" >/dev/null 2>&1 || MISSING+=("$cmd")
done

if ((${#MISSING[@]} > 0)); then
  echo "Warning: missing commands: ${MISSING[*]}"
fi

if [[ ! -e /dev/kvm ]]; then
  echo "Warning: /dev/kvm not found (enable VT-x/AMD-V in BIOS)."
elif [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
  echo "Warning: no read/write access to /dev/kvm. Run: sudo usermod -aG kvm \"\$USER\""
fi

# Add an idempotent block that loads vm.<shell> to that shell's rc file
add_block() {
  local rc="$1" script="${PROJECT_DIR}/scripts/vm.$2"
  touch "$rc"
  if grep -Fxq "$START_MARK" "$rc"; then
    echo "  [skip] VMLabs block already exists in ${rc}"
  else
    {
      echo ""
      echo "$START_MARK"
      echo "[[ -f \"${script}\" ]] && source \"${script}\""
      echo "$END_MARK"
    } >>"$rc"
    echo "  [added] VMLabs block to ${rc}"
  fi
}

if [[ "$TARGET" != "zsh" ]]; then
  add_block "$HOME/.bashrc" bash
fi
if [[ "$TARGET" != "bash" ]]; then
  add_block "${ZDOTDIR:-$HOME}/.zshrc" zsh
fi

echo "Done. Open a new terminal, or reload the file above with: source <file>"
