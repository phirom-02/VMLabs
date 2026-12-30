# ==========================================
# VMLabs - Zsh CLI Wrapper & Tab Completion
# ==========================================

export VMLABS_DIR="${${(%):-%x}:A:h:h}"
export VMLABS_DEFAULT_FILE="$VMLABS_DIR/.default"

alias vmlab='cd "$VMLABS_DIR"'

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
          local -a files=( "$VMLABS_DIR"/instances/*.mk(N) )
          if (( ${#files} == 0 )); then
            echo "No VM instances found in $VMLABS_DIR/instances/"
            return 0
          fi

          local f name
          for f in "${files[@]}"; do
            name="${f:t:r}"
            make -C "$VMLABS_DIR" --no-print-directory status INSTANCE="$name" RAW=1
          done | "$VMLABS_DIR/scripts/status.sh" --table
        fi
        return 0
      fi

      # Live polling loop in a subshell so Ctrl+C exits cleanly without altering shell traps
      (
        trap 'exit 0' INT
        local out f name
        local -a files
        while true; do
          if [[ -n "$target" ]]; then
            out="$(make -C "$VMLABS_DIR" --no-print-directory status INSTANCE="$target" FORCE_COLOR=1)"
          else
            files=( "$VMLABS_DIR"/instances/*.mk(N) )
            if (( ${#files} == 0 )); then
              out="No VM instances found in $VMLABS_DIR/instances/"
            else
              out="$(
                for f in "${files[@]}"; do
                  name="${f:t:r}"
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
# Zsh Tab Completion
# ==========================================

_vm() {
  local -a commands instances flags
  commands=(
    'use:Set or show the default VM instance'
    'list:List all configured instances'
    'status:Show VM status (-w to watch live)'
    'check:Validate profile, disk, and KVM'
    'start:Start VM headless (-aw to await boot)'
    'display:Start VM with display window'
    'console:Connect to the VM via SSH'
    'stop:Gracefully shut down the VM'
    'restart:Stop and restart the VM'
    'backup:Create a qcow2 backup'
    'install:Create a VM and boot it from an ISO'
    'clone:Copy an instance under a new name'
    'remove:Delete an instance and its disk'
    'help:Show usage help'
  )

  if (( CURRENT == 2 )); then
    _describe -t commands 'vm commands' commands
    return
  fi

  local subcmd="${words[2]}"
  instances=( "$VMLABS_DIR"/instances/*.mk(N:t:r) )

  case "$subcmd" in
    status)
      flags=( '-w:Watch status live' '--watch:Watch status live' '-n:Polling interval in seconds' '--interval:Polling interval in seconds' )
      _describe -t flags 'status options' flags
      _describe -t instances 'vm instances' instances
      ;;
    start)
      flags=( '-aw:Wait until SSH is ready' '--await:Wait until SSH is ready' '-t:Timeout in seconds' '--timeout:Timeout in seconds' )
      _describe -t flags 'start options' flags
      _describe -t instances 'vm instances' instances
      ;;
    install)
      flags=( '--size:Disk size' '--ram:Memory in MB' '--cpus:Number of CPUs' '--user:SSH user' )
      local -a isos=( "$VMLABS_DIR"/iso/*.iso(N:t) )
      _describe -t flags 'install options' flags
      (( CURRENT > 3 )) && _describe -t isos 'installer ISOs' isos
      ;;
    clone)
      (( CURRENT == 3 )) && _describe -t instances 'source instance' instances
      ;;
    remove)
      flags=( '--keep-disk:Keep the disk image' )
      _describe -t flags 'remove options' flags
      _describe -t instances 'vm instances' instances
      ;;
    use|check|display|console|stop|restart|backup)
      _describe -t instances 'vm instances' instances
      ;;
  esac
}

(( $+functions[compdef] )) && compdef _vm vm
