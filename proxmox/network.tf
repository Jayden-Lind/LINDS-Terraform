# The network of jd-proxmox-02. The NIC is a ConnectX-4 Lx with two ports:
#   ens5f1np1  vmbr0, the LAN, VLAN aware
#   ens5f0np0  the WAN, no bridge. JD-Router-01 has VF 0 of this port as its
#              wan0 (vms-jd-router.tf).
#
# WARNING: Do not add a bridge on the WAN port. A bridge attaches the host to
# the WAN.
#
# NOTE: The Proxmox API cannot set the VF settings, the offloads of ens5f1np1
# or the IPv6 setting of the WAN port. They are in /etc/network/interfaces and
# /usr/local/sbin/sriov-wan-setup.sh on the host.

resource "proxmox_network_linux_bridge" "lan" {
  node_name = local.nodes.jd.name
  name      = "vmbr0"
  comment   = "LAN"

  address    = "10.0.50.246/24"
  gateway    = "10.0.50.1"
  vlan_aware = true
  mtu        = 1500

  # The NIC filters at most 512 VLANs in hardware, so the list is short.
  # CAUTION: Add each new VLAN of JD-Router-01 here, or the bridge drops its
  # tagged traffic.
  vids = "50-100"

  ports = ["ens5f1np1"]
}

# The storage address on VLAN 53. The Talos nodes reach NFS and iSCSI on the
# host directly, not through the router. jd-truenas-01.linds.com.au and the
# targetPortal of democratic-csi point here.
resource "proxmox_network_linux_vlan" "storage_vlan53" {
  node_name = local.nodes.jd.name
  name      = "vmbr0.53"
  comment   = "k8s storage - direct L2 to VLAN 53"

  address = "10.0.53.246/24"
}
