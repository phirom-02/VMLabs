#!/usr/bin/env bash
set -euo pipefail

START_MARK="# >>> VMLabs >>>"
END_MARK="# <<< VMLabs <<<"

TMP_FILE="$(mktemp)"
trap 'rm -f -- "$TMP_FILE"' EXIT
found=0
failed=0

for rc in "$HOME/.bashrc" "${ZDOTDIR:-$HOME}/.zshrc"; do
  if [[ ! -f "$rc" ]] || ! grep -Fxq "$START_MARK" "$rc"; then
    continue
  fi
  found=1

  # Fails on a block with no end marker, which would swallow the rest of the file
  if ! awk -v start="$START_MARK" -v end="$END_MARK" '
    $0 == start { skip=1; next }
    $0 == end   { skip=0; next }
    !skip       { print }
    END         { exit skip }
  ' "$rc" >"$TMP_FILE"; then
    echo "The VMLabs block in ${rc} has no end marker. Left unchanged; remove it by hand." >&2
    failed=1
    continue
  fi

  # Write in place to keep the file's permissions, and any symlink to it
  cat "$TMP_FILE" >"$rc"
  echo "Removed VMLabs from ${rc}."
done

if ((!found)); then
  echo "No VMLabs entry found in ~/.bashrc or ~/.zshrc."
  exit 0
fi

echo "Your disks, ISOs, and instance configs were left untouched."
echo "Open a new terminal for the change to take effect."
exit "$failed"
