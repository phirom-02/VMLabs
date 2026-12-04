# ==========================================
# VMLabs - Multi-instance KVM Manager
# ==========================================

PROJECT_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))

DEFAULT_INSTANCE := $(shell cat $(PROJECT_DIR)/.default 2>/dev/null)
INSTANCE ?= $(DEFAULT_INSTANCE)
INSTANCE_CONF := $(PROJECT_DIR)/instances/$(INSTANCE).mk

-include $(INSTANCE_CONF)

KVM ?= qemu-system-x86_64 -enable-kvm
QEMU_IMG ?= qemu-img
CPU_MODEL ?= host

DISK_PATH := $(PROJECT_DIR)/$(DISK)
PID_DIR := $(PROJECT_DIR)/run
PIDFILE := $(PID_DIR)/$(VM_NAME).pid
STOPPING_FILE := $(PID_DIR)/$(VM_NAME).stopping
USER_FILE := $(PID_DIR)/$(VM_NAME).user

# Resolved at parse time so a whole recipe can branch on it (each recipe line runs in its own shell)
VM_PID := $(shell cat "$(PIDFILE)" 2>/dev/null)
VM_ALIVE := $(if $(VM_PID),$(shell kill -0 "$(VM_PID)" 2>/dev/null && echo 1))

KVM_FLAGS = \
	-name $(VM_NAME) \
	-cpu $(CPU_MODEL) \
	-m $(RAM) \
	-smp $(CPUS) \
	-drive file=$(DISK_PATH),format=qcow2 \
	-netdev user,id=net0,hostfwd=tcp:127.0.0.1:$(SSH_PORT)-:22,hostfwd=tcp:127.0.0.1:$(HTTP_PORT)-:80 \
	-device $(NETWORK_MODEL),netdev=net0 \
	-pidfile $(PIDFILE)

# ==========================================
# Targets
# ==========================================

.PHONY: all list require-instance check start display stop restart status console backup

all: check start

# List available instances
list:
	@echo "Available VM instances:"
	@for f in $(PROJECT_DIR)/instances/*.mk; do \
		[ -f "$$f" ] && basename "$$f" .mk; \
	done

# Ensure an instance is selected and its profile exists
require-instance:
	@test -n "$(INSTANCE)" || (echo "Specify an instance or set a default with 'vm use <instance>'" && exit 1)
	@test -f "$(INSTANCE_CONF)" || (echo "Instance not found: $(INSTANCE)" && exit 1)
	@test -n "$(VM_NAME)" || (echo "VM_NAME missing in $(INSTANCE_CONF)" && exit 1)

# Check environment and configuration
check: require-instance
	@test -f "$(DISK_PATH)" || (echo "Disk not found: $(DISK_PATH)" && exit 1)
	@command -v $(firstword $(KVM)) >/dev/null || (echo "$(firstword $(KVM)) not installed" && exit 1)
	@test -e /dev/kvm || (echo "KVM unavailable (/dev/kvm not found)" && exit 1)
ifneq ($(VM_ALIVE),1)
	@for port in $(SSH_PORT) $(HTTP_PORT); do \
		if timeout 1 bash -c "exec 3<>/dev/tcp/127.0.0.1/$$port" 2>/dev/null; then \
			echo "Port 127.0.0.1:$$port is already in use (another VM or service). Change SSH_PORT/HTTP_PORT in instances/$(INSTANCE).mk"; \
			exit 1; \
		fi; \
	done
endif
	@echo "Instance $(INSTANCE) is ready."

# Start VM (headless)
start: check
ifeq ($(VM_ALIVE),1)
	@echo "$(VM_NAME) is already running."
else
	@mkdir -p "$(PID_DIR)"
	@if [ -n "$(SSH_USER)" ]; then \
		printf '%s\n' "$(SSH_USER)" > "$(USER_FILE)"; \
	else \
		default_user="$(DEFAULT_SSH_USER)"; \
		if [ -z "$$default_user" ] && [ -s "$(USER_FILE)" ]; then \
			default_user="$$(cat "$(USER_FILE)")"; \
		fi; \
		default_user="$${default_user:-$$USER}"; \
		printf "SSH user for $(VM_NAME) [%s]: " "$$default_user"; \
		read -r input_user; \
		printf '%s\n' "$${input_user:-$$default_user}" > "$(USER_FILE)"; \
	fi
	@rm -f "$(PIDFILE)" "$(STOPPING_FILE)"
	$(KVM) $(KVM_FLAGS) -display none -daemonize
endif
	@if [ "$(WAIT)" = "1" ]; then \
		"$(PROJECT_DIR)/scripts/status.sh" --wait "$(VM_NAME)" "$(PIDFILE)" "$(SSH_PORT)" "$(WAIT_TIMEOUT)"; \
	fi

# Start VM with display window
display: check
ifeq ($(VM_ALIVE),1)
	@echo "$(VM_NAME) is already running."
else
	@mkdir -p "$(PID_DIR)"
	@if [ -n "$(SSH_USER)" ]; then \
		printf '%s\n' "$(SSH_USER)" > "$(USER_FILE)"; \
	else \
		default_user="$(DEFAULT_SSH_USER)"; \
		if [ -z "$$default_user" ] && [ -s "$(USER_FILE)" ]; then \
			default_user="$$(cat "$(USER_FILE)")"; \
		fi; \
		default_user="$${default_user:-$$USER}"; \
		printf "SSH user for $(VM_NAME) [%s]: " "$$default_user"; \
		read -r input_user; \
		printf '%s\n' "$${input_user:-$$default_user}" > "$(USER_FILE)"; \
	fi
	@rm -f "$(PIDFILE)" "$(STOPPING_FILE)"
	$(KVM) $(KVM_FLAGS) >/dev/null 2>&1 &
endif
	@if [ "$(WAIT)" = "1" ]; then \
		"$(PROJECT_DIR)/scripts/status.sh" --wait "$(VM_NAME)" "$(PIDFILE)" "$(SSH_PORT)" "$(WAIT_TIMEOUT)"; \
	fi

# VM status
status: require-instance
	@NO_HEADER="$(NO_HEADER)" FORCE_COLOR="$(FORCE_COLOR)" "$(PROJECT_DIR)/scripts/status.sh" "$(VM_NAME)" "$(PIDFILE)" "$(STOPPING_FILE)" "$(SSH_PORT)"

# SSH connection
console: require-instance
	@if [ ! -f "$(PIDFILE)" ] || ! kill -0 "$$(cat "$(PIDFILE)")" 2>/dev/null; then \
		echo "$(VM_NAME) is not running. Start it with: vm start $(INSTANCE)"; \
		exit 1; \
	fi
	@user="$(SSH_USER)"; \
	if [ -z "$$user" ] && [ -s "$(USER_FILE)" ]; then \
		user="$$(cat "$(USER_FILE)")"; \
	fi; \
	if [ -z "$$user" ]; then \
		user="$(DEFAULT_SSH_USER)"; \
	fi; \
	if [ -z "$$user" ]; then \
		printf "SSH user for $(VM_NAME) [%s]: " "$$USER"; \
		read -r input_user; \
		user="$${input_user:-$$USER}"; \
		printf '%s\n' "$$user" > "$(USER_FILE)"; \
	fi; \
	exec ssh -p "$(SSH_PORT)" "$$user@127.0.0.1"

# Graceful shutdown (WAIT=1 blocks until QEMU exits)
stop: require-instance
ifneq ($(VM_ALIVE),1)
	@rm -f "$(PIDFILE)" "$(STOPPING_FILE)"
	@echo "$(VM_NAME) is not running."
else
	@if [ -f "$(STOPPING_FILE)" ]; then \
		echo "$(VM_NAME) is already stopping."; \
		exit 0; \
	fi; \
	user="$(SSH_USER)"; \
	if [ -z "$$user" ] && [ -s "$(USER_FILE)" ]; then \
		user="$$(cat "$(USER_FILE)")"; \
	fi; \
	if [ -z "$$user" ]; then \
		user="$(DEFAULT_SSH_USER)"; \
	fi; \
	if [ -z "$$user" ]; then \
		printf "SSH user for $(VM_NAME) [%s]: " "$$USER"; \
		read -r input_user; \
		user="$${input_user:-$$USER}"; \
	fi; \
	touch "$(STOPPING_FILE)"; \
	out="$$(ssh -p "$(SSH_PORT)" "$$user@127.0.0.1" 'echo VMLABS_SHUTDOWN_SENT; exec sudo /usr/sbin/shutdown -h now')"; \
	rc=$$?; \
	case "$$out" in \
		*VMLABS_SHUTDOWN_SENT*) ;; \
		*) rm -f "$(STOPPING_FILE)"; echo "Could not reach $(VM_NAME) over SSH (exit $$rc)." >&2; exit 1 ;; \
	esac; \
	if [ "$$rc" -ne 0 ] && [ "$$rc" -ne 255 ]; then \
		rm -f "$(STOPPING_FILE)"; \
		echo "Shutdown command failed inside $(VM_NAME) (exit $$rc). Check the guest sudoers rule in README.md." >&2; \
		exit 1; \
	fi; \
	echo "Shutdown requested for $(VM_NAME)."
	@if [ "$(WAIT)" = "1" ]; then \
		"$(PROJECT_DIR)/scripts/status.sh" --wait-exit "$(VM_NAME)" "$(VM_PID)" "$(WAIT_TIMEOUT)" && \
		rm -f "$(PIDFILE)" "$(STOPPING_FILE)"; \
	fi
endif

# Restart VM: wait for power-off, then start with the saved SSH user
restart: require-instance
	@$(MAKE) INSTANCE="$(INSTANCE)" WAIT=1 stop
	@$(MAKE) INSTANCE="$(INSTANCE)" SSH_USER="$$(cat "$(USER_FILE)" 2>/dev/null)" start

# Backup to a timestamped qcow2 (requires stopped VM)
backup: require-instance
	@test -f "$(DISK_PATH)" || (echo "Disk not found: $(DISK_PATH)" && exit 1)
	@test "$(VM_ALIVE)" != "1" || (echo "Stop VM before backup" && exit 1)
	@mkdir -p "$(PROJECT_DIR)/backups"
	@backup="$(PROJECT_DIR)/backups/$(VM_NAME)-$$(date +%Y%m%d-%H%M%S).qcow2"; \
	echo "Backing up $(VM_NAME) to $$backup"; \
	$(QEMU_IMG) convert -p -O qcow2 "$(DISK_PATH)" "$$backup"
