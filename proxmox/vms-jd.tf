# The Talos nodes at JD (jd-proxmox-02): talos-cp-01 is 10.0.53.200, and
# talos-worker-01 to 04 are 10.0.53.201 to .204. The MACs below are the keys
# of the DHCP reservations for maintenance mode.

module "talos_cp_jd" {
  source = "./modules/talos-node"

  nodes = {
    "talos-cp-01" = { mac_address = "BC:24:11:D4:F3:C1", affinity = local.jd_ccd[2] }
  }

  role           = "controlplane"
  node_name      = local.nodes.jd.name
  datastore_id   = local.datastores.jd
  cores          = 8
  memory         = 16384
  cpu_flags      = local.guest_cpu_flags
  vlan_id        = 53
  network_queues = 8
  cdrom_file_id  = proxmox_virtual_environment_download_file.talos_iso_jd.id
}

module "talos_workers_jd" {
  source = "./modules/talos-node"

  nodes = {
    "talos-worker-01" = { mac_address = "02:24:11:d4:f3:d1", affinity = local.jd_ccd[3] }
    "talos-worker-02" = { mac_address = "02:24:11:d4:f3:d2", affinity = local.jd_ccd[4] }
    "talos-worker-03" = { mac_address = "02:24:11:d4:f3:d3", affinity = local.jd_ccd[5] }
    "talos-worker-04" = { mac_address = "02:24:11:d4:f3:d4", affinity = local.jd_ccd[6] }
  }

  role           = "worker"
  node_name      = local.nodes.jd.name
  datastore_id   = local.datastores.jd
  cores          = 8
  memory         = 16384
  cpu_flags      = local.guest_cpu_flags
  vlan_id        = 53
  network_queues = 8
  cdrom_file_id  = proxmox_virtual_environment_download_file.talos_iso_jd.id
}

# JD-VyOS-01 (1100), the old router, is not managed here. It has a NIC at net1
# and none at net0, and the provider would add a net0 to it.

# JD-DC-01-old (1102): the domain controller that VM 1114 replaced. It is
# stopped. Delete it, and this resource, when the owner says.

resource "proxmox_virtual_environment_vm" "jd_dc" {
  name      = "JD-DC-01-old"
  vm_id     = 1102
  node_name = local.nodes.jd.name

  agent {
    enabled = true
  }

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 8
    numa         = true
    # As local.guest_cpu_flags, and no nested virtualization.
    flags = concat(["-nested-virt"], local.guest_cpu_flags)
  }

  memory {
    dedicated = 32784
    floating  = 0 # ballooning off
  }

  bios    = "ovmf"
  machine = "pc-q35-11.0+pve2"
  on_boot = false # retired
  # Never start it: it would come up with the name and address of VM 1114.
  started = false

  # A change of an attribute must not restart the VM.
  reboot_after_update = false

  boot_order    = ["scsi0"]
  scsi_hardware = "virtio-scsi-single"

  startup {
    order    = "2"
    up_delay = "100"
  }

  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 40
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    mac_address = "BC:24:11:6E:FE:3F"
    queues      = 8
  }

  operating_system {
    type = "win11"
  }

  lifecycle {
    prevent_destroy = true
  }
}

# JD-DC-01 (1114): a domain controller and DNS server, cloned from the Windows
# template. LINDS-Ansible prepares the clone (docs/windows).

resource "proxmox_virtual_environment_vm" "jd_dc_01" {
  name      = "JD-DC-01"
  vm_id     = 1114
  node_name = local.nodes.jd.name

  # outputs.tf reads the DHCP address of the guest through the agent.
  agent {
    enabled = true
  }

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 4
    affinity     = local.jd_ccd[0]
    flags        = concat(["-nested-virt"], local.guest_cpu_flags)
  }

  memory {
    dedicated = 8192
    floating  = 0 # ballooning off
  }

  bios = "ovmf"
  # Pinned, as the template is: Windows notices when its chipset version moves.
  machine = "pc-q35-11.0+pve2"
  on_boot = true

  # A change of an attribute must not restart the VM.
  reboot_after_update = false

  boot_order    = ["scsi0"]
  scsi_hardware = "virtio-scsi-single"

  # A Windows OS type gives the guest a hardware clock in local time.
  operating_system {
    type = "win11"
  }

  startup {
    order    = "2" # before JD-FS-01
    up_delay = "100"
  }

  clone {
    vm_id = local.windows_template_vm_id
  }

  # Matches the template: a real EFI variable store with Secure Boot on.
  efi_disk {
    datastore_id      = local.datastores.jd
    type              = "4m"
    pre_enrolled_keys = true
  }

  # The disk of the template is 60 GB. Windows extends C: to this size on the
  # first boot.
  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 80
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  # Untagged on vmbr0, as the other JD servers: VLAN 50.
  network_device {
    bridge = "vmbr0"
    model  = "virtio"
    queues = 4
  }

  lifecycle {
    # The clone source is only read at create time.
    ignore_changes = [clone]
  }
}

# JD-FS-01 (1113): the file server, cloned from the Windows template.
#
# NOTE: The data disk is not in this resource. `disk` is ignored, so Terraform
# does not detach or resize it. LINDS-Ansible attaches it
# (playbooks/windows/data-disk.yml).

resource "proxmox_virtual_environment_vm" "jd_fs_01" {
  name      = "JD-FS-01"
  vm_id     = 1113
  node_name = local.nodes.jd.name

  # outputs.tf reads the DHCP address of the guest through the agent.
  agent {
    enabled = true
  }

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 8
    numa         = true
    affinity     = local.jd_ccd[7]
    # No nested virtualization.
    flags = concat(["-nested-virt"], local.guest_cpu_flags)
  }

  memory {
    dedicated = 16384
    floating  = 0 # ballooning off
  }

  bios = "ovmf"
  # Pinned, as the template is: Windows notices when its chipset version moves.
  machine = "pc-q35-11.0+pve2"
  on_boot = true

  # A change of an attribute must not restart the VM.
  reboot_after_update = false

  boot_order    = ["scsi0"]
  scsi_hardware = "virtio-scsi-single"

  # A Windows OS type gives the guest a hardware clock in local time.
  operating_system {
    type = "win11"
  }

  startup {
    order    = "3" # after JD-DC-01
    up_delay = "60"
  }

  clone {
    vm_id = local.windows_template_vm_id
  }

  # Matches the template: a real EFI variable store with Secure Boot on.
  efi_disk {
    datastore_id      = local.datastores.jd
    type              = "4m"
    pre_enrolled_keys = true
  }

  # The disk of the template is 60 GB. Windows extends C: to this size on the
  # first boot.
  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 80
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  # Untagged on vmbr0, as the other JD servers: VLAN 50.
  network_device {
    bridge = "vmbr0"
    model  = "virtio"
    queues = 8
  }

  lifecycle {
    # The clone source is only read at create time.
    ignore_changes = [clone, disk]
  }
}

# JD-FS-01-old (1103): the file server that VM 1113 replaced. It is stopped,
# and its data disk is on VM 1113. Delete it, and this resource, when the
# owner says.

resource "proxmox_virtual_environment_vm" "jd_fs" {
  name      = "JD-FS-01-old"
  vm_id     = 1103
  node_name = local.nodes.jd.name

  # Set to true only after the guest agent is installed. If not, each read
  # waits for agent.timeout.
  agent {
    enabled = false
  }

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 8
    numa         = true
    # No nested virtualization.
    flags = concat(["-nested-virt"], local.guest_cpu_flags)
  }

  memory {
    dedicated = 16384
    floating  = 0 # ballooning off
  }

  bios    = "ovmf"
  machine = "pc-q35-11.0+pve2"
  on_boot = false # retired
  # Never start it: it would come up with the name and address of VM 1113.
  started = false

  # A change of an attribute must not restart the VM.
  reboot_after_update = false

  efi_disk {
    datastore_id      = local.datastores.jd
    type              = "4m"
    pre_enrolled_keys = false # no secure boot; Server 2025 does not need it
  }

  boot_order    = var.windows_server_iso_file_id != null ? ["scsi0", "ide2"] : ["scsi0"]
  scsi_hardware = "virtio-scsi-single"

  startup {
    order    = "3" # after JD-DC-01
    up_delay = "60"
  }

  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 80
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  # The install media. Set windows_server_iso_file_id to null after the build:
  # that detaches the drive.
  dynamic "cdrom" {
    for_each = var.windows_server_iso_file_id != null ? [1] : []

    content {
      file_id   = var.windows_server_iso_file_id
      interface = "ide2"
    }
  }

  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    mac_address = "BC:24:11:F5:01:03"
    queues      = 8
  }

  operating_system {
    type = "win11"
  }

  lifecycle {
    prevent_destroy = true
  }
}

# JD-Minecraft-01 (1110): stopped. It has SeaBIOS, i440fx, the LSI SCSI
# controller and no NIC. See README.md.

resource "proxmox_virtual_environment_vm" "jd_minecraft" {
  name      = "JD-Minecraft-01"
  vm_id     = 1110
  node_name = local.nodes.jd.name

  started = false
  on_boot = false

  cpu {
    cores = 8
  }

  memory {
    dedicated = 32768
  }

  boot_order = ["scsi0"]

  # The default of Proxmox, set here so that Terraform does not change it.
  scsi_hardware = "lsi"

  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 50
  }

  lifecycle {
    prevent_destroy = true
  }
}

# JD-Dev-02 (1111): a stopped scratch VM on VLAN 58.

resource "proxmox_virtual_environment_vm" "jd_dev" {
  name      = "JD-Dev-02"
  vm_id     = 1111
  node_name = local.nodes.jd.name

  started = false
  on_boot = false

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 4
  }

  memory {
    dedicated = 16384
  }

  bios       = "ovmf"
  machine    = "q35"
  boot_order = ["scsi0"]

  scsi_hardware = "virtio-scsi-pci"

  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 50
  }

  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    mac_address = "BC:24:11:51:74:1A"
    vlan_id     = 58
    firewall    = true
  }

  lifecycle {
    prevent_destroy = true
  }
}

# JD-Torrent-01 (104): cloned from the Ubuntu template.

resource "proxmox_virtual_environment_vm" "jd_torrent" {
  name      = "JD-Torrent-01"
  tags      = ["torrent"]
  node_name = local.nodes.jd.name

  agent {
    enabled = true
  }

  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 8
    affinity     = local.jd_ccd[0]
    flags        = local.guest_cpu_flags
    numa         = true
  }

  memory {
    dedicated = 16384
  }

  bios          = "ovmf"
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"

  startup {
    order      = "6"
    up_delay   = "60"
    down_delay = "60"
  }

  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 16
    cache        = "none"
    # discard and ssd, so that the weekly fstrim of the guest frees space on
    # the zvol.
    discard  = "on"
    iothread = true
    ssd      = true
  }

  clone {
    vm_id = local.ubuntu_template_vm_id
  }

  initialization {
    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }
  }

  network_device {
    bridge  = "vmbr0"
    model   = "virtio"
    vlan_id = 0
    queues  = 8
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    ignore_changes = [clone]
  }
}

# JD-Jump-01 (1112): the jump host, cloned from the Ubuntu template. It is on
# the untagged LAN (`vlan_id = 0`, VLAN 50), as the Proxmox host is. The MAC
# is fixed for a DHCP reservation.

resource "proxmox_virtual_environment_vm" "jd_jump" {
  name      = "JD-Jump-01"
  vm_id     = 1112
  tags      = ["jumpbox"]
  node_name = local.nodes.jd.name

  agent {
    enabled = true
  }

  # CAUTION: The provider compares the flags in order. A new order restarts
  # the VM.
  cpu {
    type         = "host"
    architecture = "x86_64"
    cores        = 8
    flags = [
      "-md-clear", "-spec-ctrl", "-amd-no-ssb", "-hv-evmcs", "+aes", "-amd-ssbd",
      "-hv-tlbflush", "-ibpb", "+pcid", "+pdpe1gb", "-ssbd", "-virt-ssbd",
    ]
    numa     = true
    affinity = local.jd_ccd[0]
  }

  memory {
    dedicated = 16384
    floating  = 0 # ballooning off
  }

  bios          = "ovmf"
  machine       = "q35"
  on_boot       = true
  scsi_hardware = "virtio-scsi-single"

  startup {
    order      = "7" # after JD-Torrent-01
    up_delay   = "30"
    down_delay = "30"
  }

  # 64 GiB. expand-root-lv.service of the template grows the root filesystem
  # on the first boot.
  disk {
    datastore_id = local.datastores.jd
    interface    = "scsi0"
    size         = 64
    cache        = "none"
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  clone {
    vm_id = local.ubuntu_template_vm_id
  }

  initialization {
    datastore_id = local.datastores.jd

    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }

    user_data_file_id = proxmox_virtual_environment_file.jump_cloud_config.id
  }

  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    mac_address = "BC:24:11:5A:1B:12"
    vlan_id     = 0
    queues      = 4
  }

  operating_system {
    type = "l26"
  }

  # The clone source is only read at create time.
  lifecycle {
    ignore_changes = [clone]
  }
}

# The cloud-init snippet for cloned guests.

resource "proxmox_virtual_environment_file" "kube_cloud_config" {
  content_type = "snippets"
  datastore_id = "local"
  node_name    = local.nodes.jd.name

  source_raw {
    data      = <<-EOF
      #cloud-config
      package_update: true
      package_upgrade: true
      packages:
        - qemu-guest-agent
    EOF
    file_name = "kube.cloud-config.yaml"
  }
}

# The cloud-init of JD-Jump-01. It installs Claude Code from the apt repository
# of Anthropic, and the Remote Control user service.
#
# NOTE: Remote Control needs a login that cloud-init cannot do. After a build:
#   ssh jayden@jd-jump-01
#   claude          # /login
#   claude-rc start
#
# WARNING: Do not put credentials in this file. The repository is public.
#
# WARNING: The permission mode is bypassPermissions. This guest has sudo and
# the SSH keys of the hosts, so the login of the Anthropic account controls
# all of them.

resource "proxmox_virtual_environment_file" "jump_cloud_config" {
  content_type = "snippets"
  datastore_id = "local"
  node_name    = local.nodes.jd.name

  source_raw {
    data      = <<-EOF
      #cloud-config
      hostname: jd-jump-01
      fqdn: jd-jump-01.linds.com.au
      preserve_hostname: false
      timezone: Australia/Melbourne

      users:
        - name: jayden
          groups: [adm, sudo]
          sudo: "ALL=(ALL) NOPASSWD:ALL"
          shell: /bin/bash
          lock_passwd: false
          ssh_authorized_keys:
            - "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDPWOKxGwpEJ/BU5h71sdPWdnuTgZzx4KRlApHZpoPJUYwDQUHYCXCHsbRrgRUTOuzCJ0Z5HAkDRBUJP8duHgtW7heCv2Emb5HfIbQFierkJnaSwjT68B9JNS8z4w6nNUPViXlPn4IN/hmt2YAWts1i+7xQf0laxyZiHvqm2CQyKUpWYg5KrGgLurZdatDAfEcTgxmVB2OzEH9JREn9pW/9wYIB3dJX5Exvbq8y4ptDiTx2q42DRybHVifIKkAKxOE/pvfTIN++7IKXq6G8uWKefrHLDzdyzpXIg+yqN/uWHb0rWRVe6wmI5EwIlL0jdro/3skbw3bSORDIpZaMWZL+F18HhNW9eW7vKGK2heWzehBlUmmwXJiR3C6qmLiv+lBMvgGB/UZ4eA9x5hvVdQ8WQDJnzdjXhnsmd9yS9btGsm4Gqz+WQGYPHs2GsLMfWlY5TAxM/Qn2Q4SDj7/QHjGsGMYQ+RhHchdjEART8Tiae/+SuA0BZxVPO6QDwLPCYVs= root@jd-dev-01"

      write_files:
        # Deferred to the final stage: `write-files` normally runs before
        # `users-groups`, and these all land in jayden's home.
        - path: /home/jayden/.claude/settings.json
          owner: jayden:jayden
          permissions: "0644"
          defer: true
          content: |
            {
              "permissions": {
                "defaultMode": "auto",
                "additionalDirectories": ["/home/jayden"]
              },
              "skipDangerousModePermissionPrompt": true
            }

        - path: /home/jayden/.config/systemd/user/claude-remote-control.service
          owner: jayden:jayden
          permissions: "0644"
          defer: true
          content: |
            [Unit]
            Description=Claude Code Remote Control server (unattended)
            Documentation=https://code.claude.com/docs/en/remote-control
            After=network-online.target
            Wants=network-online.target

            [Service]
            Type=simple
            WorkingDirectory=/home/jayden/work
            Environment=HOME=/home/jayden
            Environment=CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX=jd-jump-01
            ExecStart=/usr/bin/claude remote-control --permission-mode bypassPermissions
            # Server mode exits by design after ~10 min of unreachable network,
            # so a restart is the normal path back, not an error path.
            Restart=always
            RestartSec=10
            # Never latch the unit off: before the first /login every start
            # fails, and it must come up on its own once credentials exist.
            StartLimitIntervalSec=0
            StandardOutput=journal
            StandardError=journal

            [Install]
            WantedBy=default.target

        - path: /home/jayden/.local/bin/claude-rc
          owner: jayden:jayden
          permissions: "0755"
          defer: true
          content: |
            #!/usr/bin/env bash
            # Manage the unattended Claude Code Remote Control server.
            export XDG_RUNTIME_DIR=/run/user/$(id -u)
            U=claude-remote-control.service
            case "$${1:-url}" in
              url)
                journalctl --user -u "$U" -n 400 --no-pager -o cat 2>/dev/null \
                  | grep -o 'https://claude.ai/code?environment=env_[A-Za-z0-9]*' | tail -1
                journalctl --user -u "$U" -n 400 --no-pager -o cat 2>/dev/null \
                  | grep -oE "$(hostname)-[a-z-]+" | tail -1 | sed 's/^/session: /'
                ;;
              status)  systemctl --user status "$U" --no-pager ;;
              logs)    journalctl --user -u "$U" -f -o cat ;;
              restart) systemctl --user restart "$U" && echo restarted ;;
              stop)    systemctl --user stop "$U" && echo stopped ;;
              start)   systemctl --user start "$U" && echo started ;;
              *) echo "usage: claude-rc {url|status|logs|restart|stop|start}" >&2; exit 2 ;;
            esac

        - path: /etc/profile.d/zz-local-bin.sh
          permissions: "0644"
          content: |
            case ":$PATH:" in
              *":$HOME/.local/bin:"*) ;;
              *) PATH="$HOME/.local/bin:$PATH" ;;
            esac

      package_update: true
      package_upgrade: true
      packages:
        - qemu-guest-agent
        - ca-certificates
        - curl
        - git
        - gnupg
        - jq
        - ripgrep
        - tmux
        - unzip
      runcmd:
        - systemctl enable --now qemu-guest-agent
        - systemctl is-active --quiet qemu-guest-agent
        # Claude Code from Anthropic's signed apt repo, stable channel.
        - install -d -m 0755 /etc/apt/keyrings
        - curl -fsSL https://downloads.claude.ai/keys/claude-code.asc -o /etc/apt/keyrings/claude-code.asc
        # Fail loudly rather than installing from an unexpected key.
        - gpg --show-keys --with-colons /etc/apt/keyrings/claude-code.asc | grep -q '^fpr:::::::::31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE:'
        - echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main" > /etc/apt/sources.list.d/claude-code.list
        - DEBIAN_FRONTEND=noninteractive apt-get update
        - DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold dist-upgrade
        - DEBIAN_FRONTEND=noninteractive apt-get -y install claude-code
        - DEBIAN_FRONTEND=noninteractive apt-get -y autoremove --purge
        # k9s publishes no apt package - `apt-cache policy k9s` returns nothing
        # on Ubuntu - so it was previously listed under `packages:` and silently
        # never installed. Pinned binary instead, and unlike the key check above
        # this one runs under `set -e` in a subshell, so a checksum mismatch
        # actually prevents the install rather than just printing.
        - |
          (
            set -e
            cd /tmp
            K9S=v0.51.0
            curl -fsSL -O https://github.com/derailed/k9s/releases/download/$K9S/k9s_Linux_amd64.tar.gz
            curl -fsSL -O https://github.com/derailed/k9s/releases/download/$K9S/checksums.sha256
            # Anchored: the checksums file also lists an .sbom.json that is not
            # downloaded here, and a loose grep would fail on the missing file.
            grep -E '^[a-f0-9]{64}  k9s_Linux_amd64\.tar\.gz$' checksums.sha256 | sha256sum -c -
            tar -xzf k9s_Linux_amd64.tar.gz k9s
            install -m 0755 k9s /usr/local/bin/k9s
            rm -f k9s k9s_Linux_amd64.tar.gz checksums.sha256
          )
        # --- Remote Control -------------------------------------------------
        - install -d -o jayden -g jayden -m 0700 /home/jayden/.claude
        - install -d -o jayden -g jayden -m 0755 /home/jayden/work
        - chown -R jayden:jayden /home/jayden/.claude /home/jayden/.config /home/jayden/.local
        # The user manager must run without a login session for the service to
        # survive SSH disconnects and come back after a reboot.
        - loginctl enable-linger jayden
        # enable-linger brings the user manager up asynchronously; without this
        # /run/user/<uid> may not exist yet and `systemctl --user` below fails.
        - systemctl start user@$(id -u jayden).service
        # Pre-accept workspace trust for the server's working directory. The
        # server refuses to start in an untrusted directory and there is no
        # non-interactive trust command, so the state file is seeded directly.
        # /home/jayden itself cannot be the working directory - Claude Code
        # never persists trust for a home directory, by design - so sessions
        # root in ~/work and reach the rest of the home through the
        # additionalDirectories grant in settings.json above.
        - runuser -u jayden -- python3 -c "import json,os;p='/home/jayden/.claude.json';d=json.load(open(p)) if os.path.exists(p) else {};d.setdefault('projects',{}).setdefault('/home/jayden/work',{})['hasTrustDialogAccepted']=True;json.dump(d,open(p,'w'),indent=2)"
        - runuser -u jayden -- env XDG_RUNTIME_DIR=/run/user/$(id -u jayden) systemctl --user daemon-reload
        # Enabled, not started: there are no credentials yet. See the header.
        - runuser -u jayden -- env XDG_RUNTIME_DIR=/run/user/$(id -u jayden) systemctl --user enable claude-remote-control.service
    EOF
    file_name = "jd-jump-01.cloud-config.yaml"
  }

  # WARNING: Do not rewrite the file on the host. Proxmox makes the cloud-init
  # instance-id from its content, so cloud-init would run again at the next
  # boot. For a rebuild, replace both:
  #   -replace=proxmox_virtual_environment_file.jump_cloud_config
  #   -replace=proxmox_virtual_environment_vm.jd_jump
  lifecycle {
    ignore_changes = [source_raw]
  }
}
