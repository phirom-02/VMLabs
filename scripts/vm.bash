# ==========================================
# VMLabs - Bash CLI Wrapper & Tab Completion
# ==========================================
# Bash port of vm.zsh. Keep the two in sync.

VMLABS_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
export VMLABS_DIR
export VMLABS_DEFAULT_FILE="$VMLABS_DIR/.default"

alias vmlab='cd "$VMLABS_DIR"'

# Print the names of files in <dir> with extension <ext>, without the extension
_vm_names() {
  local f
  for f in "$VMLABS_DIR/$1"/*."$2"; do
    [[ -e "$f" ]] && basename "$f" ".$2"
  done
  return 0
}

vm() {
  local cmd="${1:-help}"

  case "$cmd" in
    use)
      local target="${2:-}"
      if [[ -z "$target" ]]; then
        if [[ -s "$VMLABS_DEFAULT_FILE" ]]; then
          echo "Default VM instance: $(cat "$VMLABS_DEFAULT_FILE")"
        else
          echo "No default VM instance set. Run: vm use <instance>"
        fi
        return 0
      fi

      if [[ ! -f "$VMLABS_DIR/instances/${target}.mk" ]]; then
        echo "Instance not found: $target" >&2
        return 1
      fi

      printf '%s\n' "$target" > "$VMLABS_DEFAULT_FILE"
      echo "Default VM instance set to: $target"
      ;;

    list)
      make -C "$VMLABS_DIR" --no-print-directory list
      ;;

    status)
      local watch_mode=0 interval=2 target=""
      shift
      while (( $# > 0 )); do
        case "$1" in
          -w|--watch) watch_mode=1 ;;
          -n|--interval)
            if [[ -n "${2:-}" ]]; then
              interval="$2"
              shift
            fi
            ;;
          *) target="$1" ;;
        esac
        shift
      done

      if (( ! watch_mode )); then
        if [[ -n "$target" ]]; then
          make -C "$VMLABS_DIR" --no-print-directory status INSTANCE="$target"
        else
          local -a names
          mapfile -t names < <(_vm_names instances mk)
          if (( ${#names[@]} == 0 )); then
            echo "No VM instances found in $VMLABS_DIR/instances/"
            return 0
          fi

          local name
          for name in "${names[@]}"; do
            make -C "$VMLABS_DIR" --no-print-directory status INSTANCE="$name" RAW=1
          done | "$VMLABS_DIR/scripts/status.sh" --table
        fi
        return 0
      fi

      # Live polling loop in a subshell so Ctrl+C exits cleanly without altering shell traps
      (
        trap 'exit 0' INT
        local out name
        local -a names
        while true; do
          if [[ -n "$target" ]]; then
            out="$(make -C "$VMLABS_DIR" --no-print-directory status INSTANCE="$target" FORCE_COLOR=1)"
          else
            mapfile -t names < <(_vm_names instances mk)
            if (( ${#names[@]} == 0 )); then
              out="No VM instances found in $VMLABS_DIR/instances/"
            else
              out="$(
                for name in "${names[@]}"; do
                  make -C "$VMLABS_DIR" --no-print-directory status INSTANCE="$name" RAW=1
                done | FORCE_COLOR=1 "$VMLABS_DIR/scripts/status.sh" --table
              )"
            fi
          fi

          printf '\033[H\033[2J'
          printf 'VMLabs Status (every %ss | %s | Ctrl+C to exit)\n\n' "$interval" "$(date +%H:%M:%S)"
          printf '%s\n' "$out"
          sleep "$interval"
        done
      )
      ;;

    start)
      local wait_flag=0 timeout="" target=""
      shift
      while (( $# > 0 )); do
        case "$1" in
          -aw|--await) wait_flag=1 ;;
          -t|--timeout)
            if [[ -n "${2:-}" ]]; then
              timeout="$2"
              shift
            fi
            ;;
          *) target="$1" ;;
        esac
        shift
      done

      local -a make_args=( -C "$VMLABS_DIR" --no-print-directory start )
      [[ -n "$target" ]] && make_args+=( INSTANCE="$target" )
      (( wait_flag )) && make_args+=( WAIT=1 )
      [[ -n "$timeout" ]] && make_args+=( WAIT_TIMEOUT="$timeout" )

      make "${make_args[@]}"
      ;;

    display|check|stop|restart|console|backup)
      local target="${2:-}"
      if [[ -n "$target" ]]; then
        make -C "$VMLABS_DIR" --no-print-directory "$cmd" INSTANCE="$target"
      else
        make -C "$VMLABS_DIR" --no-print-directory "$cmd"
      fi
      ;;

    install)
      "$VMLABS_DIR/scripts/create.sh" "${@:2}"
      ;;

    clone)
      case $# in
        2) make -C "$VMLABS_DIR" --no-print-directory clone NEW="$2" ;;
        3) make -C "$VMLABS_DIR" --no-print-directory clone INSTANCE="$2" NEW="$3" ;;
        *)
          echo "Usage: vm clone [source] <new>" >&2
          return 1
          ;;
      esac
      ;;

    remove)
      local keep_disk=0 target=""
      shift
      while (( $# > 0 )); do
        case "$1" in
          --keep-disk) keep_disk=1 ;;
          -*)
            echo "Unknown option: $1" >&2
            return 1
            ;;
          *)
            if [[ -n "$target" ]]; then
              echo "Remove one instance at a time." >&2
              return 1
            fi
            target="$1"
            ;;
        esac
        shift
      done

      if [[ -z "$target" ]]; then
        echo "Usage: vm remove [--keep-disk] <instance>" >&2
        return 1
      fi

      make -C "$VMLABS_DIR" --no-print-directory remove INSTANCE="$target" KEEP_DISK="$keep_disk"
      ;;

    help|-h|--help)
      echo "VMLabs - Multi-instance KVM/QEMU Manager"
      echo ""
      echo "Usage: vm <command> [options] [instance]"
      echo ""
      echo "Commands:"
      echo "  use [instance]                    Set or show the default VM instance"
      echo "  list                              List all configured instances"
      echo "  status [-w] [-n sec] [instance]   Show status (-w to watch live)"
      echo "  check [instance]                  Validate profile, disk, and KVM"
      echo "  start [-aw] [-t sec] [instance]   Start headless (-aw to wait until running)"
      echo "  display [instance]                Start with a graphical display window"
      echo "  console [instance]                Connect to the VM via SSH"
      echo "  stop [instance]                   Gracefully shut down the VM"
      echo "  restart [instance]                Stop and restart the VM"
      echo "  backup [instance]                 Create a qcow2 backup (VM must be stopped)"
      echo "  install <new> [iso]               Create a VM and boot its installer (-h for options)"
      echo "  clone [source] <new>              Copy an instance (default if source is omitted)"
      echo "  remove [--keep-disk] <instance>   Delete the profile and disk (asks to confirm)"
      echo "  help                              Show this help message"
      ;;

    *)
      echo "Unknown command: $cmd" >&2
      echo "Run 'vm help' to see available commands." >&2
      return 1
      ;;
  esac
}

# ==========================================
# Bash Tab Completion
# ==========================================

_vm() {
  local cur="${COMP_WORDS[COMP_CWORD]}" prev="${COMP_WORDS[COMP_CWORD-1]}"
  local flags="" name
  local -a names=()
  COMPREPLY=()

  if (( COMP_CWORD == 1 )); then
    mapfile -t COMPREPLY < <(compgen -W "use list status check start display console stop restart backup install clone remove help" -- "$cur")
    return
  fi

  # These options take a value there is nothing to suggest for
  case "${COMP_WORDS[1]}:$prev" in
    status:-n|status:--interval|start:-t|start:--timeout) return ;;
    install:--size|install:--ram|install:--cpus|install:--user) return ;;
  esac

  case "${COMP_WORDS[1]}" in
    status)  flags="-w --watch -n --interval" ;;
    start)   flags="-aw --await -t --timeout" ;;
    install) flags="--size --ram --cpus --user --help" ;;
    remove)  flags="--keep-disk" ;;
  esac

  if [[ "$cur" == -* ]]; then
    mapfile -t COMPREPLY < <(compgen -W "$flags" -- "$cur")
    return
  fi

  case "${COMP_WORDS[1]}" in
    install)
      if (( COMP_CWORD > 2 )); then
        mapfile -t names < <(_vm_names iso iso)
        names=( "${names[@]/%/.iso}" )
      fi
      ;;
    clone)
      (( COMP_CWORD == 2 )) && mapfile -t names < <(_vm_names instances mk)
      ;;
    use|status|check|start|display|console|stop|restart|backup|remove)
      mapfile -t names < <(_vm_names instances mk)
      ;;
  esac

  # Matched by hand instead of compgen -W, which would split names with spaces
  for name in "${names[@]}"; do
    [[ "$name" == "$cur"* ]] && COMPREPLY+=( "$(printf '%q' "$name")" )
  done
  return 0
}

complete -F _vm vm
