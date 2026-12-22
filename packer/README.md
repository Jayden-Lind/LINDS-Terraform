# packer

Packer builds the templates that the guests are cloned from: the Ubuntu LTS
template (this folder) and the Windows Server template
([`windows/`](windows/)).

**NOTE:** A new template does not change the clones that exist. They are full
clones.

## Ubuntu template

The computer that runs Packer must trust the internal CA, because the
certificate of the Proxmox host is from it ([deploy](../deploy/README.md),
"Install").

1. Copy `packer_jd.pkrvars.hcl.example` to `packer_jd.pkrvars.hcl`. Put your
   values in it.
2. Run `packer init .`
3. Run `packer build -var-file=packer_jd.pkrvars.hcl .`

- Give the Proxmox password as `PKR_VAR_proxmox_password`. Do not write it in
  the vars file.
- Packer logs in to the guest with an SSH key (`ssh_private_key_file`). The
  template has no password.
- The VMID of the template (`template_vm_id`, default 150) must be the same as
  `ubuntu_template_vm_id` in `proxmox/locals.tf`.
- For the next LTS, change `ubuntu_version`, `iso_url` and `iso_checksum` in
  `variables.pkr.hcl`. The checksums are at
  `https://releases.ubuntu.com/<version>/SHA256SUMS`.

The template is the minimal server with the kernel for a VM
(`linux-image-virtual`). `scripts/harden-and-trim.sh` removes the packages and
units that a VM does not use, and installs the settings in `files/`: SSH
logins with a key only, kernel settings, a list of kernel modules that do not
load, and `jayden` as the default account.

**CAUTION:** LINDS-Ansible `roles/common` applies the same list and the same
files to the hosts that it manages. Keep the two the same.

To give each clone a package, add it to `packages` in `http/user-data`.

## Windows Server template

`windows/` installs Windows Server on a Proxmox host with no person at the
keyboard. It adds the VirtIO drivers and the guest agent, runs sysprep and
makes template 160. Each site has its own template, so there is a vars file
for each site. `proxmox/vms-jd.tf` and `proxmox/vms-linds.tf` clone the
templates. LINDS-Ansible does all the steps after the clone: the name, the
address, the domain join and the promotion (LINDS-Ansible `docs/windows`).

### Before you start

- Put the two ISOs on the `local` storage of the host: the Windows Server ISO,
  and `virtio-win-0.1.302.iso` from
  `https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/archive-virtio/virtio-win-0.1.302-1/`.
- Install `xorriso` on the computer that runs Packer.
- The build network (`build_vlan`, default 300) needs DHCP and a route back to
  the computer that runs Packer.
- If a template with the VMID exists, remove it first (`qm destroy 160`).

**WARNING:** Do not use virtio-win 0.1.285. Its storage drivers can return
the wrong data on Windows Server 2025. See the
[known issues](https://pve.proxmox.com/wiki/Windows_VirtIO_Drivers#Known_Issues).

### Procedure

1. Go to `windows/`.
2. Copy the example of the site, for example
   `packer_linds.pkrvars.hcl.example`, to `packer_linds.pkrvars.hcl`. Put your
   values in it.
3. Run `packer init .`
4. Run `packer build -var-file=packer_linds.pkrvars.hcl .` The build takes
   about 20 minutes.
5. To make a server that `proxmox/vms-linds.tf` defines, run:

   ```shell
   terraform -chdir=proxmox apply -target=proxmox_virtual_environment_vm.linds_dc2
   terraform -chdir=proxmox output windows_bootstrap_addresses
   ```

   The output is the DHCP address of the clone.

### What to know

- **The image is selected by name** (`windows_image_name`). The name must be
  the same as in the ISO. To list the names, run
  `dism /Get-WimInfo /WimFile:<cd>:\sources\install.wim`. The default is the
  Standard edition (Desktop Experience) of the Evaluation ISO.
- **An Evaluation edition cannot change after a promotion.** LINDS-Ansible
  changes the edition with a product key before it promotes a domain
  controller (`playbooks/windows/edition.yml`).
- **`admin_password` is the password of the local Administrator of each
  clone** until Ansible joins it to the domain. It must be the same as
  `vault_windows_bootstrap_password` in LINDS-Ansible. If it changes, build
  the template again. Use letters and digits only.
- **A clone accepts WinRM only when its setup is complete**, and only from
  `winrm_allowed_sources` (`clone-open-winrm.ps1`). Windows Server 2025 locks
  the Administrator for ten minutes after ten refused logons.
- **`C:` is the last partition on the disk** (`os-partition-last.ps1`), so
  the first boot of a clone can extend `C:` to the size of its disk.
- The VMID of the template (`template_vm_id`, default 160) must be the same
  as `windows_template_vm_id` in `proxmox/locals.tf`.
