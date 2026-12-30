# VMLabs

A lightweight, declarative multi-instance KVM/QEMU virtual machine manager built with GNU Make. Define each VM as a small `.mk` profile and manage its full lifecycle from anywhere in your terminal.

## Features

- **Declarative Profiles:** Configure CPU, RAM, disk path, network model, port forwarding, and default SSH user per VM in `instances/*.mk`.
- **Headless & Display Modes:** Launch VMs silently in the background (`vm start`) or with a graphical window (`vm display`).
- **Default Profile Switching:** Set an active default VM with `vm use <instance>` and override it per command when needed.
- **Interactive SSH User Prompting:** Confirm or override the SSH user at boot (defaulting to `DEFAULT_SSH_USER`), then reuse it automatically for `console`, `stop`, and `restart`.
- **Live 5-State Status Table:** Color-coded status output distinguishing `BOOTING`, `RUNNING`, `STOPPING`, `STOPPED`, and `CRASHED` via PID tracking and SSH banner checks.
- **Loopback-Only Port Forwarding:** Binds forwarded SSH and HTTP ports strictly to `127.0.0.1` so guest services are not exposed on your LAN.
- **Portable & Self-Contained:** Auto-detects the clone directory, includes Bash and Zsh tab completion, and ships with idempotent `install.sh` and `uninstall.sh` scripts.

## Directory Structure

```text
VMLabs/
├── Makefile                        # Core KVM/QEMU orchestration targets
├── install.sh                      # Idempotent setup script
├── uninstall.sh                    # Cleanly removes shell integration
├── instances/
│   └── debian-lab.mk.example       # Template VM profile
├── scripts/
│   ├── vm.bash                     # Bash CLI wrapper and tab completion
│   ├── vm.zsh                      # Zsh CLI wrapper and tab completion
│   ├── clone.sh                    # Instance cloning with port assignment
│   ├── create.sh                   # New instance from an installer ISO
│   ├── lib.sh                      # Shared name and port checks
│   ├── remove.sh                   # Instance removal with confirmation
│   └── status.sh                   # Color-coded 5-state status table
├── disks/                          # qcow2 disk images (gitignored)
├── iso/                            # OS installation ISOs (gitignored)
├── run/                            # Runtime PID, user, and state files (gitignored)
└── backups/                        # qcow2 disk backups (gitignored)
```

## Prerequisites

- Linux host with hardware virtualization enabled (`/dev/kvm`)
- `qemu-system-x86_64` and `qemu-img`
- `make`
- `openssh-client`
- `socat`
- Bash 4+ or Zsh

Install dependencies for your distribution:

**Debian / Ubuntu**
```bash
sudo apt update && sudo apt install -y qemu-system-x86 qemu-utils make openssh-client socat
```

**Fedora**
```bash
sudo dnf install -y qemu-system-x86 qemu-img make openssh-clients socat
```

**Arch Linux**
```bash
sudo pacman -S qemu-full make openssh socat
```

Make sure your user has permission to access `/dev/kvm`:

```bash
sudo usermod -aG kvm "$USER"
newgrp kvm
```

## Installation

Clone the repository anywhere on your machine and run `install.sh`:

```bash
git clone https://github.com/<your-username>/VMLabs.git ~/VMLabs
cd ~/VMLabs
./install.sh
```

`install.sh` creates the required runtime directories, sets executable permissions on `scripts/*.sh`, checks for missing dependencies, and adds a marked block to the startup file of your login shell (`~/.bashrc` or `~/.zshrc`). To choose the shell yourself:

```bash
./install.sh --shell bash    # or zsh, or both
```

Then open a new terminal, or reload the file:

```bash
source ~/.bashrc    # Bash
source ~/.zshrc     # Zsh
```

## Creating an Instance

### From an Installer ISO

Put an ISO in `iso/`, then:

```bash
vm install debian-lab
vm install --size 40G --ram 4096 --cpus 4 --user admin debian-lab debian-13.iso
```

This creates the disk and profile, picks unused host ports, and boots the installer in a display window. The ISO name can be omitted if `iso/` holds only one. Include the SSH server in the install and create the same user you passed as `--user` (your host user name by default). After the installer reboots, the VM starts from its disk.

Installers usually ignore `vm stop`. To cancel an install, close the display window, then run `vm remove <instance>` to discard it.

### By Hand

1. **Copy the example profile:**
   ```bash
   cp instances/debian-lab.mk.example instances/debian-lab.mk
   ```

2. **Edit `instances/debian-lab.mk`:**
   ```makefile
   VM_NAME          := debian-lab
   DISK             := disks/debian-lab.qcow2
   RAM              := 2048
   CPUS             := 2
   DEFAULT_SSH_USER := admin
   SSH_PORT         := 2222
   HTTP_PORT        := 8080
   NETWORK_MODEL    := virtio-net-pci
   ```

3. **Create a `qcow2` disk image** (if you do not already have one):
   ```bash
   qemu-img create -f qcow2 disks/debian-lab.qcow2 20G
   ```

## Usage

### Set a Default Instance

```bash
vm use debian-lab    # saves default instance to .default
vm use               # shows current default instance
```

Once a default is set, `[instance]` is optional for all commands except `vm remove`. Pass another instance name at any time for a one-off override (for example, `vm start ubuntu-test`).

### CLI Reference

| Command | Description |
| :--- | :--- |
| `vm use [instance]` | Set or display the default VM instance |
| `vm list` | List all configured instances in `instances/`, marking the default with `(default)` |
| `vm status [instance]` | Show status table (all instances if omitted) |
| `vm check [instance]` | Validate profile, disk image, QEMU binary, and `/dev/kvm` |
| `vm start [instance]` | Start the VM headless in the background |
| `vm display [instance]` | Start the VM with a graphical display window |
| `vm console [instance]` | Connect to the VM via SSH (`127.0.0.1:SSH_PORT`) |
| `vm stop [instance]` | Gracefully shut down the VM with its virtual power button |
| `vm restart [instance]` | Stop and restart the VM (reuses the active SSH user) |
| `vm backup [instance]` | Create a `qcow2` backup in `backups/` (VM must be stopped) |
| `vm install [options] <new> [iso]` | Create a disk and profile, then boot the installer ISO in a display window (`-h` lists the options) |
| `vm clone [source] <new>` | Copy a stopped instance's profile and disk under a new name, with unused host ports (source defaults to the default instance) |
| `vm remove [--keep-disk] <instance>` | Permanently delete a stopped instance's profile and disk after confirmation (backups are kept) |
| `vmlab` | Alias to `cd` into the VMLabs directory |

### Status Table

Running `vm status` inspects each VM's PID, shutdown state, and SSH banner:

```text
INSTANCE         STATUS     PID      SSH
---------------- ---------- -------- ----------------
debian-lab       RUNNING    18422    127.0.0.1:2222
ubuntu-test      BOOTING    19014    -
docker-node      STOPPING   17301    -
arch-box         STOPPED    -        -
```

| State | Meaning |
| :--- | :--- |
| `BOOTING` | QEMU process is alive, waiting for the guest SSH daemon |
| `RUNNING` | Guest SSH daemon is responding on `127.0.0.1:SSH_PORT` |
| `STOPPING` | Graceful shutdown command was sent, waiting for exit |
| `STOPPED` | VM is powered off cleanly |
| `CRASHED` | Stale PID detected without a shutdown marker (automatically cleaned) |

### SSH User Resolution

On `vm start` or `vm display`, VMLabs prompts for the SSH username with `DEFAULT_SSH_USER` pre-filled—press `Enter` to accept or type a different user for that session. The selected user is saved to `run/<vm>.user` and reused by `vm console`, `vm stop`, and `vm restart`.

To skip the prompt when invoking `make` directly:

```bash
make start INSTANCE=debian-lab SSH_USER=admin
```

## Guest Setup for Graceful Shutdown (`vm stop`)

`vm stop` presses the VM's virtual power button (ACPI) through the QEMU monitor socket at `run/<vm>.monitor`. Most Linux guests running systemd need no setup.

A guest that is still early in its boot can miss the signal; run `vm stop` again. `vm restart` waits up to `STOP_TIMEOUT` seconds (60 by default) for the shutdown.

### Shutting down over SSH

If a guest ignores the power button, add `STOP_VIA := ssh` to its profile. SSH is also used automatically when the monitor socket cannot be reached. `vm stop` then runs `sudo /usr/sbin/shutdown -h now` over non-interactive SSH, so allow passwordless shutdown for your user inside the guest:

```bash
echo "<user> ALL=(ALL) NOPASSWD: /usr/sbin/shutdown" | sudo tee /etc/sudoers.d/<user>-shutdown
sudo chmod 440 /etc/sudoers.d/<user>-shutdown
```

For passwordless SSH login from your host:

```bash
ssh-copy-id -p 2222 <user>@127.0.0.1
```

## Uninstall

Remove the VMLabs block from `~/.bashrc` and `~/.zshrc` without touching your disks, ISOs, or instance profiles:

```bash
cd ~/VMLabs
./uninstall.sh
```

Open a new terminal for the change to take effect.

## License

MIT
