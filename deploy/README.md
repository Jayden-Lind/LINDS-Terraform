# deploy

Merging to `main` applies the Talos and Cilium parts of [`proxmox/`](../proxmox/)
to the cluster. The workflow [`Deploy`](../.github/workflows/deploy.yaml)
starts [`linds-tf-deploy`](linds-tf-deploy) on `jd-jump-01`, through the
runner of the private repository LINDS-Deploy. The script gets `main`. When
there is a commit that it has not deployed, it does these steps in order.
The same steps [by hand](#the-same-steps-by-hand) are at the end of this page.

1. Control plane machine config (`-target=talos_machine_configuration_apply.controlplane`).
2. Worker machine configs, both sites.
3. The Cilium release and its BGP / LB resources. On a version change it
   pulls the new agent image onto one node at a time first.
4. `talosctl upgrade` on every node whose running Talos or schematic differs
   from what its machine config now names: the JD workers, then the LINDS
   workers, then the control plane. Before draining the node that holds the
   Postgres primary, it promotes the replica.

Before the first step, between steps and between nodes, it waits for a
healthy cluster: API ready, every node Ready and schedulable, every Cilium
agent ready and current, Postgres healthy with all instances ready. If the
cluster is not healthy after 15 minutes, it stops.

Each step is a targeted plan, saved and checked before it is applied. A plan
that holds anything outside a short allowlist (the `guard` program at the top
of the script) stops the deploy before it applies anything. The allowlist
covers the Talos configs, schematics and boot ISOs, the Talos VMs' cdrom and
nothing else on them, the Cilium release, and the renewal of the Talos admin
client certificate. A Talos change that would replace a VM, a NIC change on a
running node, or a new `talos_machine_secrets` all stop the deploy.

**NOTE:** The Talos admin client certificate and the kubeconfig are valid for
one year. In their last month, the Talos provider plans new ones
(`client_configuration` of `talos_machine_secrets`, and
`talos_cluster_kubeconfig`). The next deploy applies them in its first step,
with the control plane config. The secrets of the cluster do not change, and
no node restarts. A `talosconfig` or `kubeconfig` file that you saved before
the renewal stops at the end date of the old certificate. Get new ones with
`terraform -chdir=proxmox output -raw talosconfig` and `... -raw kubeconfig`.
While new credentials wait, a dry run or a preview does not plan the Cilium
release: a plan cannot use a kubeconfig that does not exist yet.

Before you merge, each pull request shows what the merge does. See
[Previews of pull requests](#previews-of-pull-requests).

## Previews of pull requests

When a pull request or `main` changes, `linds-tf-deploy --previews` looks at
the open pull requests. It previews a pull request from a branch of this repository. It
never previews a pull request from a fork.

For each pull request, it does these steps:

1. It gets the commit that GitHub makes for a merge into `main`. If the pull
   request has a conflict with `main`, it sets the status `preview/proxmox`
   to error and stops.
2. If the pull request changes nothing under `proxmox/`, the status says that
   a merge deploys nothing.
3. If not, it does a dry run of the merge commit, the same as
   `--dry-run --ref`. It also does a dry run of `main`, once for each commit
   of `main`, to compare with.
4. It sets the commit status `preview/proxmox`: what the deploy applies, or
   why it stops.
5. It writes one comment on the pull request: the changes of each step, the
   Talos upgrades, and the changes left for a manual apply. It shows only
   what the pull request adds to `main`. A later preview changes the same
   comment.

The preview runs again when the pull request or `main` changes. It names
resources only. The repository is public, and a plan can hold secrets, so the
plans stay in `~/.local/state/linds-tf-preview/logs/` on `jd-jump-01`.

The previews run from main's copy of the script, never from the copy in a
pull request. They use their own state folder,
`~/.local/state/linds-tf-preview/`, so a preview never holds the lock of the
deploy. Their plans do not take the state lock.

**NOTE:** A dry run runs the Terraform code of the pull request: `terraform
init` gets its providers, and a data source runs in the plan. Previews run
only for branches of this repository, so only code that you or Renovate push
runs.

## What it does not do

- **Any other change in `proxmox/`.** At the end of each deploy it plans
  everything without targets, applies none of it, and logs what is left for a
  manual apply. It never runs an apply without targets.
- **`bootstrap/` and `packer/`.** `bootstrap/` keeps local state in the
  working checkout and holds the state backend itself.
- **Unseal Vault.** A Talos upgrade drains `vault-0`'s node, and Vault restarts
  sealed. Vault then unseals itself (LINDS-Kubernetes,
  `docs/vault-unseal.md`). The deploy asks Vault at the end. If Vault is
  sealed, the deploy says so in its log and its GitHub status.
- **Downgrade Talos, or skip a minor release.** Either stops the deploy before
  it upgrades any node.
- **Check that Talos supports a new Kubernetes minor.** Talos refuses the
  machine config of a minor that it does not support, so the deploy fails at
  its first step and changes nothing. `renovate.json5` holds the Kubernetes
  minor for that reason: change its limit together with the Talos minor.

## Why the runner is in a private repository

The deploy must run inside the network: the state backend, both Proxmox APIs
and the Talos API are only reachable from the LAN. So it runs on a GitHub
Actions runner on `jd-jump-01`.

This repository is public. On a public repository, a pull request from a fork
can ask for a self-hosted runner, and each job log is public. So the runner
belongs to the private repository LINDS-Deploy, and the workflow `Deploy` of
this repository only starts a workflow there. The token for that is a secret
of the environment `deploy`, which only the branch `main` can use. The
workflow of LINDS-Deploy always deploys `main`. No secret of the hosts is at
GitHub. See the README of LINDS-Deploy.

The `talos_machine` resource in provider 0.12 can upgrade nodes inside a
`terraform apply`. It is not used for two reasons. It applies config in
`AUTO` mode, which reboots a node without draining it when a change needs a
reboot; `apply_mode = "no_reboot"` exists in `talos.tf` to prevent exactly
that. And its drain has no answer to the Postgres primary's
PodDisruptionBudget.

## Install

1. Install the runner. See the README of LINDS-Deploy.
2. Make the computer trust the internal CA. The certificates of the two
   Proxmox hosts are from it, and Terraform and Packer check them.
   LINDS-Ansible does this on `jd-jump-01`: `playbooks/jump.yml`, tag
   `certificates`.
3. On `jd-jump-01`, as `jayden`, make the clone of the deploy and the clone of
   the previews, and install the two units:

   ```shell
   git clone https://github.com/Jayden-Lind/LINDS-Terraform.git ~/.local/state/linds-tf-deploy/repo
   git clone https://github.com/Jayden-Lind/LINDS-Terraform.git ~/.local/state/linds-tf-preview/repo
   mkdir -p ~/.config/systemd/user
   cp ~/.local/state/linds-tf-deploy/repo/deploy/systemd/linds-tf-{deploy,preview}.service ~/.config/systemd/user/
   systemctl --user daemon-reload
   ```

4. Read what a deploy would do:
   `~/.local/state/linds-tf-deploy/repo/deploy/linds-tf-deploy --dry-run`
5. Put the secret `DEPLOY_TOKEN` in the environment `deploy` of this
   repository. See the README of LINDS-Deploy.

It reads `~/LINDS-Terraform/proxmox/terraform.tfvars` and `backend.conf`
(override with `LINDS_TF_DEPLOY_TFVARS` / `LINDS_TF_DEPLOY_BACKEND_CONFIG` in
`systemctl --user edit linds-tf-deploy.service`). `gh` must be logged in for
the commit statuses. Everything else it needs comes from the state, or it
downloads it and checks the release checksum: `talosctl` of the release the
control plane runs, and `kubectl-cnpg` of the operator's version.

The first run deploys whatever `main` is. When the cluster already matches
`main`, that run changes nothing.

## Day to day

| To | Do |
| --- | --- |
| Watch a deploy | `journalctl --user -t linds-tf-deploy -f` (by identifier: `-u` misses the lines short-lived commands print, which journald cannot tie to the unit once they exit) |
| See how it went | The `deploy/proxmox` status on the commit in GitHub: the current step while it runs, then the result. The runs are on the Actions page of LINDS-Deploy |
| Get told when it fails | Nothing to do: `LindsTerraformDeployFailed` goes to Discord through Alertmanager. It keeps firing while the latest commit's deploy stands failed, and resolves when a later deploy succeeds |
| See what a merge would do | The comment and the `preview/proxmox` status on the pull request. By hand: `~/.local/state/linds-tf-deploy/repo/deploy/linds-tf-deploy --dry-run [--ref <branch>]` (a branch or a PR's head, e.g. `renovate/cilium-1.x`) |
| Preview the pull requests now | `systemctl --user start linds-tf-preview.service` |
| Preview all pull requests again | `systemctl --user start linds-tf-preview.service` after `rm ~/.local/state/linds-tf-preview/previews.json` |
| Read the log of the previews | `journalctl --user -t linds-tf-preview -f`. The full plans are in `~/.local/state/linds-tf-preview/logs/` |
| Deploy now | `gh workflow run deploy.yaml -R Jayden-Lind/LINDS-Deploy -f repository=LINDS-Terraform`, or `systemctl --user start linds-tf-deploy.service` on `jd-jump-01` |
| Pause it | `touch ~/.local/state/linds-tf-deploy/paused` (survives reboots; dry runs still work). `rm` it to resume |
| Retry a failed commit, after fixing the cause | `~/.local/state/linds-tf-deploy/repo/deploy/linds-tf-deploy --retry`. A new commit on `main` retries by itself |

A run that finds nothing new exits at once. A later run does not try a failed
commit again. LINDS-Deploy also starts a run by itself a few times each day;
GitHub can start that run some hours late. A run stopped part-way, by a reboot
of the box or a `systemctl stop`, leaves any node mid-upgrade to finish by
itself. The next run waits for
the cluster to be healthy, and stops with an alert if a node is still
cordoned.

The copy of the script that deploys a commit is that commit's own, so a change
to the deploy takes effect with the merge that makes it.

## Changing what it may apply

Add a rule to `guard` in the script: an address pattern, the action lists
allowed (`["update"]`, `["delete", "create"]`, ...), and for an update,
optionally `only`, the attributes it may change. Then add the resource to a
`plan_targets` call. Check the result against a real plan:

```shell
terraform -chdir=proxmox plan -out=/tmp/x.tfplan -target=...
terraform -chdir=proxmox show -json /tmp/x.tfplan |
  jq -r "$(sed -n "/^read -r -d '' guard <<'JQ'/,/^JQ$/{//!p}" deploy/linds-tf-deploy)"
```

It prints one line for each change the deploy would refuse.

## The same steps by hand

Use this procedure when the deploy cannot run. Run the commands in the root
of the repository.

### Applying machine config and Cilium changes

Three targeted applies, in this order:

```shell
# 1. control plane: machine config, and on a Kubernetes bump the API server,
#    controller-manager and scheduler
terraform -chdir=proxmox apply -target=talos_machine_configuration_apply.controlplane

# 2. workers
terraform -chdir=proxmox apply \
  -target=talos_machine_configuration_apply.worker \
  -target=talos_machine_configuration_apply.worker_linds

# 3. Cilium release and its BGP / LB custom resources
terraform -chdir=proxmox apply \
  -target=helm_release.cilium -target=null_resource.cilium_bgp_config
```

Nothing reboots. Steps 1 and 2 restart the kubelet when its image changes, and
step 1 restarts the control plane pods on a Kubernetes bump, which is why it
goes first: kubelets must not run ahead of the API server. The targets pull in
what they depend on — the image factory schematic, the boot ISO and the VMs'
cdrom — and refresh the `talos_installer_images` output. Step 3 depends on the
control plane config, so it cannot run before step 1.

Use the targets rather than a bare `terraform apply`. An untargeted apply acts
on every guest in this module, including whatever else has drifted, and not
every VM sets `reboot_after_update = false`. Read `terraform plan` first if
you do want one.

The Cilium agents roll two at a time. Pulling the new images beforehand keeps
that short, but do it one node at a time on the JD site: the node disks and
etcd share one pool, and seven nodes pulling at once has stalled etcd long
enough for Talos to restart the API server.

```shell
talosctl --nodes 10.0.53.201 image pull --namespace cri quay.io/cilium/cilium:v1.20.2
```

### Upgrading the machine image on running nodes

Talos upgrades are in-place via `talosctl upgrade`. The installer image is a
schematic ID plus a version; both come from Terraform.

Bump `local.talos_version` in `proxmox/talos.tf` and run steps 1 and 2 above
first. That rewrites the installer reference in each node's config, downloads
the new boot ISO, and updates the output the next command reads.

Use a `talosctl` from the minor release the cluster is running now (`talosctl
version` prints both sides), which is what Sidero recommends for upgrades.

```shell
cd proxmox/
terraform output -json talos_installer_images
```

That prints the exact image reference per CPU vendor — `amd` for the JD nodes
(EPYC 7B13 / Zen 3), `intel` for the LINDS nodes (Xeon E5 v4 / Broadwell).
The two are currently the same image; see `proxmox/talos-schematic.tf`.

Workers first, control plane last:

```shell
export TALOSCONFIG=proxmox/talosconfig
AMD=$(terraform -chdir=proxmox output -json talos_installer_images | jq -r .amd)
INTEL=$(terraform -chdir=proxmox output -json talos_installer_images | jq -r .intel)

for node in 10.0.53.201 10.0.53.202 10.0.53.203 10.0.53.204; do
  talosctl upgrade --nodes $node --image "$AMD" --wait
done

for node in 10.3.1.100 10.3.1.101; do
  talosctl upgrade --nodes $node --image "$INTEL" --wait
done

talosctl upgrade --nodes 10.0.53.200 --image "$AMD" --wait
```

Verify:

```shell
talosctl version --nodes 10.0.53.200,10.0.53.201,10.0.53.202,10.0.53.203,10.0.53.204,10.3.1.100,10.3.1.101
```

`talosctl upgrade` cordons and drains each node first (5 minute drain timeout).
The CNPG primary is protected by a PodDisruptionBudget that blocks its eviction,
so switch it to the other instance before draining its node:

```shell
kubectl cnpg promote linds-postgres <other-instance> -n postgresql-linds
```

If an upgrade stops at `error pulling upgrade image`, the node could not reach
the image factory in time and is still on the old version, untouched. Pull the
installer onto it and run the upgrade again:

```shell
talosctl --nodes $node image pull --namespace system "$AMD"
```

Vault is sealed whenever its pod restarts, which a drain of its node does.
It unseals itself after a few seconds. If it does not, see
`docs/vault-unseal.md` in LINDS-Kubernetes.

To move to a new Talos release, bump `local.talos_version` in
`proxmox/talos.tf` and re-run the above. Note that the schematic ID is a hash of
the kernel-arg list in `proxmox/talos-schematic.tf` — changing that list changes
the image on every node.

### VM hardware changes need a cold start

CPU flags, cores, memory and the like are read when QEMU starts. The Talos VMs
set `reboot_after_update = false`, so `terraform apply` records such a change
as *pending* and restarts nothing. A reboot from inside the guest — `talosctl
reboot`, or the one `talosctl upgrade` performs — keeps the same QEMU process
and does not pick it up. The VM has to be powered off and started again.

Shut the node down from Talos and start it from Proxmox. `qm reboot` does the
same in one command, but for the Talos VMs it has failed more often than not
(`VM quit/powerdown failed` in the task log), and a failed `qm reboot` leaves
the VM off.

**WARNING:** Find the VM by its name, not by a number that you remember. The
two Proxmox hosts use the same numbers for different VMs. `102` is
`talos-worker-01` on `jd-proxmox-02`, but a retired Windows server on
`linds-proxmox-01`. If you start a retired server, it can damage the data of
the server that replaced it.

1. Drain the node and shut it down:

   ```shell
   node=talos-worker-01 ip=10.0.53.201
   kubectl drain "$node" --ignore-daemonsets --delete-emptydir-data
   talosctl --nodes "$ip" shutdown --force --wait   # --force: already drained
   ```

2. On the Proxmox host of the node, start it again. The second line stops if
   the VM is not on this host:

   ```shell
   node=talos-worker-01
   id=$(qm list | awk -v name="$node" '$2 == name { print $1 }'); echo "$node: VM ${id:?not on this host}"
   qm pending "$id"    # what is waiting
   qm status "$id"     # wait for "stopped"
   qm start "$id"
   ```

3. Put the node back into use:

   ```shell
   kubectl wait --for=condition=Ready "node/$node" --timeout=10m
   kubectl uncordon "$node"
   ```

One node at a time, moving the CNPG primary first as above. To combine it with
a Talos upgrade under a single drain, run `talosctl upgrade --drain=false`
between the two commands of step 3.

A pending change also lands by itself the next time the Proxmox host is
rebooted. To confirm the CPU flags in `locals.tf` (`guest_cpu_flags`) are live:

```shell
talosctl --nodes 10.0.53.201 read /proc/cpuinfo | grep -m1 -ow pcid
```

### Destroying Talos VMs

```shell
terraform destroy \
  -target=module.talos_cp_jd \
  -target=module.talos_workers_jd
```

Run it twice; reboot nodes after the second run.
