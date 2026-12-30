# Shared helpers for creating instances. Sourced from the project root.

die() {
  echo "$1" >&2
  exit 1
}

# Refuse a new instance name that is invalid or already taken
check_new_name() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
    die "Invalid name: '$1' (use letters, digits, '.', '_' and '-')"
  [[ ! -e "instances/$1.mk" ]] || die "Instance already exists: $1"
  [[ ! -e "disks/$1.qcow2" ]] || die "Disk already exists: disks/$1.qcow2"
}

# Collect the ports every profile uses into used_ports, evaluated by make, and
# refuse the new name $1 if a profile already has it as VM_NAME. The ports of
# the optional profile $2 go to src_ssh and src_http.
read_profiles() {
  local f values name ssh http
  used_ports=" "
  src_ssh="" src_http=""
  for f in instances/*.mk; do
    [[ -f "$f" ]] || continue
    values="$(printf 'include %s\nprint:\n\t@echo "$(VM_NAME)|$(SSH_PORT)|$(HTTP_PORT)"\n' "$f" |
      make -s -f - print)" || die "Cannot read $f. Nothing created."
    IFS='|' read -r name ssh http <<<"$values"
    [[ "$name" != "$1" ]] || die "VM_NAME '$1' is already used by $f"
    used_ports+="$ssh $http "
    if [[ "$f" == "${2:-}" ]]; then
      src_ssh="$ssh" src_http="$http"
    fi
  done
}

# Next port after $1 that no profile claims and nothing is listening on
next_port() {
  local port=$(($1 + 1))
  while [[ "$used_ports" == *" $port "* ]] ||
    (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; do
    port=$((port + 1))
  done
  echo "$port"
}
