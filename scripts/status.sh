#!/usr/bin/env bash
set -euo pipefail

# Enable ANSI colors only on interactive terminals or when FORCE_COLOR=1 (and respect NO_COLOR)
if [[ (-t 1 || "${FORCE_COLOR:-0}" == "1") && -z "${NO_COLOR:-}" ]]; then
  BOLD='\033[1m'
  GREEN='\033[1;32m'
  YELLOW='\033[1;33m'
  RED='\033[1;31m'
  DIM='\033[2;37m'
  RESET='\033[0m'
else
  BOLD='' GREEN='' YELLOW='' RED='' DIM='' RESET=''
fi

# Read tab-separated rows (instance, status, pid, ssh) from stdin and print them
# as a table, sizing each column to its longest value
print_table() {
  local -a rows=() cells=() widths=(0 0 0 0)
  local header=$'INSTANCE\tSTATUS\tPID\tSSH'
  local row i color rule

  mapfile -t rows
  for row in "$header" "${rows[@]}"; do
    IFS=$'\t' read -r -a cells <<<"$row"
    for i in "${!widths[@]}"; do
      ((${#cells[i]} <= widths[i])) || widths[i]=${#cells[i]}
    done
  done

  IFS=$'\t' read -r -a cells <<<"$header"
  printf "%b%-*s  %-*s  %-*s  %s%b\n" "$BOLD" "${widths[0]}" "${cells[0]}" \
    "${widths[1]}" "${cells[1]}" "${widths[2]}" "${cells[2]}" "${cells[3]}" "$RESET"

  for i in "${!widths[@]}"; do
    printf -v rule '%*s' "${widths[i]}" ''
    cells[i]="${rule// /-}"
  done
  printf "%b%s  %s  %s  %s%b\n" "$DIM" "${cells[@]}" "$RESET"

  for row in "${rows[@]}"; do
    IFS=$'\t' read -r -a cells <<<"$row"
    case "${cells[1]}" in
      RUNNING) color="$GREEN" ;;
      BOOTING | STOPPING) color="$YELLOW" ;;
      CRASHED) color="$RED" ;;
      *) color="$DIM" ;;
    esac
    printf "%-*s  %b%-*s%b  %-*s  %s\n" "${widths[0]}" "${cells[0]}" \
      "$color" "${widths[1]}" "${cells[1]}" "$RESET" "${widths[2]}" "${cells[2]}" "${cells[3]}"
  done
}

is_ssh_ready() {
  local port="$1"
  timeout 1 bash -c "exec 3<>/dev/tcp/127.0.0.1/${port} && IFS= read -r -n 4 banner <&3 && [[ \"\$banner\" == \"SSH-\" ]]" 2>/dev/null
}

# RAW=1 prints the bare row, so rows of several VMs can be combined with --table
print_row() {
  if [[ "${RAW:-0}" == "1" ]]; then
    printf '%s\t%s\t%s\t%s\n' "$VM_NAME" "$1" "$2" "$3"
  else
    printf '%s\t%s\t%s\t%s\n' "$VM_NAME" "$1" "$2" "$3" | print_table
  fi
}

if [[ "${1:-}" == "--table" ]]; then
  print_table
  exit 0
fi

if [[ "${1:-}" == "--wait" ]]; then
  VM_NAME="$2"
  PIDFILE="$3"
  SSH_PORT="$4"
  TIMEOUT="${5:-60}"
  SECONDS=0

  while ((SECONDS < TIMEOUT)); do
    if [[ ! -f "$PIDFILE" ]] || ! kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      printf "\r\033[K%b%s failed to start (process exited).%b\n" "$RED" "$VM_NAME" "$RESET" >&2
      exit 1
    fi

    if is_ssh_ready "$SSH_PORT"; then
      printf "\r\033[K%s %bRUNNING%b (127.0.0.1:%s, ready in %ss)\n" \
        "$VM_NAME" "$GREEN" "$RESET" "$SSH_PORT" "$SECONDS"
      exit 0
    fi

    printf "\r\033[K%s %bBOOTING%b... (%ss/%ss)" \
      "$VM_NAME" "$YELLOW" "$RESET" "$SECONDS" "$TIMEOUT"
    sleep 1
  done

  printf "\r\033[K%bTimed out waiting for %s after %ss.%b\n" "$RED" "$VM_NAME" "$TIMEOUT" "$RESET" >&2
  exit 1
fi

VM_NAME="${1:--}"
PIDFILE="$2"
STOPPING_FILE="$3"
SSH_PORT="$4"

if [[ -f "$PIDFILE" ]]; then
  PID="$(cat "$PIDFILE")"
  if kill -0 "$PID" 2>/dev/null; then
    if [[ -f "$STOPPING_FILE" ]]; then
      print_row "STOPPING" "$PID" "-"
    elif is_ssh_ready "$SSH_PORT"; then
      print_row "RUNNING" "$PID" "127.0.0.1:${SSH_PORT}"
    else
      print_row "BOOTING" "$PID" "-"
    fi
    exit 0
  else
    rm -f "$PIDFILE"
    if [[ -f "$STOPPING_FILE" ]]; then
      rm -f "$STOPPING_FILE"
      print_row "STOPPED" "-" "-"
    else
      print_row "CRASHED" "-" "stale PID ${PID} cleaned"
    fi
    exit 0
  fi
fi

rm -f "$STOPPING_FILE"
print_row "STOPPED" "-" "-"
