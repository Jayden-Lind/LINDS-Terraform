# LINDS-Terraform

![terraform](img/tf.png)

This repository is the infrastructure of a homelab at two sites: a Proxmox
host at each site, one Talos Kubernetes cluster on both hosts, and the storage
under the cluster.

| Directory | Contents |
| --- | --- |
| [`proxmox/`](proxmox/) | The guests of both sites, the network and the storage of `jd-proxmox-02`, and the Talos and Cilium cluster |
| [`bootstrap/`](bootstrap/) | The versitygw container that has the Terraform state. It is a root module of its own, with local state |
| [`packer/`](packer/) | The Ubuntu template and the Windows Server template that the guests are cloned from |
| [`deploy/`](deploy/) | The deploy of the Talos and Cilium changes after a merge to `main` |

LINDS-Ansible configures what runs in the guests. LINDS-Kubernetes has the
workloads of the cluster.

## Sites

| Site | Host | Guests |
| --- | --- | --- |
| JD | `jd-proxmox-02` (10.0.50.246), AMD EPYC 7B13, 251 GiB RAM, three ZFS pools | The control plane, four Talos workers, the router, a domain controller, the file server, the jump host |
| LINDS | `linds-proxmox-01` (192.168.6.205), two Intel Xeon E5-2640 v4 | Two Talos workers, the router, two domain controllers, the NAS, Plex, a torrent host |

An IPsec tunnel between the two Debian routers joins the sites. Cilium uses
native routing. The nodes of each site peer with the router of that site over
BGP (ASN 64512 at JD, 64513 at LINDS) and advertise the PodCIDRs and the
Service addresses.

## How a change gets to the hosts

1. Open a pull request. GitHub Actions checks the format, validates the
   modules and lints the scripts ([`.github/workflows/ci.yaml`](.github/workflows/ci.yaml)).
   A comment on the pull request shows what a merge deploys.
2. Merge to `main`.
   - A change of Talos, Kubernetes or Cilium deploys by itself. See
     [`deploy/`](deploy/).
   - Apply all other changes by hand, with targets. See
     [`proxmox/`](proxmox/).

**WARNING:** The repository is public. Put secrets only in `terraform.tfvars`,
`backend.conf` and the `*.pkrvars.hcl` files. Git ignores them.

## The state

`proxmox/` keeps its state in an S3 bucket on `jd-s3-01`, a versitygw
container on `jd-proxmox-02`. That is the host that `proxmox/` manages. So the
container is in [`bootstrap/`](bootstrap/), a root module with local state.
Read [`bootstrap/README.md`](bootstrap/README.md) before you change it.
