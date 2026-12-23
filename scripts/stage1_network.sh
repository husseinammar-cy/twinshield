#!/bin/bash
# stage1_network.sh - build the lab network with network namespaces.
# Usage: sudo ./scripts/stage1_network.sh [original|twin|both]   (default: both)
# It only creates namespaces and veth links INSIDE them.
# It never touches eth0, eth1, lo or the host firewall.

set -e
cd "$(dirname "$0")"
source ./lab.conf

if [ "$(id -u)" -ne 0 ]; then
    echo "Run me with sudo."
    exit 1
fi

build_network() {
    P="$1"     # "" for the original, "twin_" for the twin
    echo "=== Building network with prefix '${P}' ==="

    # Stop if this network already exists (run cleanup.sh first).
    if ip netns list | awk '{print $1}' | grep -qx "${P}fw"; then
        echo "Namespace ${P}fw already exists. Run ./cleanup.sh first."
        return 1
    fi

    # 1) Create the namespaces and turn on loopback + turn off IPv6 in each.
    for ns in $LAB_NAMESPACES; do
        ip netns add "${P}${ns}"
        ip -n "${P}${ns}" link set lo up
        ip netns exec "${P}${ns}" sysctl -qw net.ipv6.conf.all.disable_ipv6=1
        ip netns exec "${P}${ns}" sysctl -qw net.ipv6.conf.default.disable_ipv6=1
    done

    # 2) Point-to-zone links: one veth pair between fw and each zone namespace.
    #    The fw end is called fw-<zone>, the zone end is called nic0.
    ip -n "${P}fw" link add fw-internet type veth peer name nic0 netns "${P}internet"
    ip -n "${P}fw" link add fw-dmz      type veth peer name nic0 netns "${P}dmz"
    ip -n "${P}fw" link add fw-servers  type veth peer name nic0 netns "${P}servers"
    ip -n "${P}fw" link add fw-mgmt     type veth peer name nic0 netns "${P}mgmt"

    # 3) Users zone has 3 clients, so fw gets a bridge (a small switch).
    ip -n "${P}fw" link add br-users type bridge
    ip -n "${P}fw" link add fw-hr      type veth peer name nic0 netns "${P}hr"
    ip -n "${P}fw" link add fw-finance type veth peer name nic0 netns "${P}finance"
    ip -n "${P}fw" link add fw-it      type veth peer name nic0 netns "${P}it"
    ip -n "${P}fw" link set fw-hr      master br-users
    ip -n "${P}fw" link set fw-finance master br-users
    ip -n "${P}fw" link set fw-it      master br-users

    # 4) Gateway addresses on the fw side.
    ip -n "${P}fw" addr add "$GW_internet/24" dev fw-internet
    ip -n "${P}fw" addr add "$GW_users/24"    dev br-users
    ip -n "${P}fw" addr add "$GW_dmz/24"      dev fw-dmz
    ip -n "${P}fw" addr add "$GW_servers/24"  dev fw-servers
    ip -n "${P}fw" addr add "$GW_mgmt/24"     dev fw-mgmt
    for dev in fw-internet fw-dmz fw-servers fw-mgmt fw-hr fw-finance fw-it br-users; do
        ip -n "${P}fw" link set "$dev" up
    done

    # 5) Endpoint addresses + default route through fw.
    ip -n "${P}internet" addr add "$IP_internet/24" dev nic0
    ip -n "${P}hr"       addr add "$IP_hr/24"       dev nic0
    ip -n "${P}finance"  addr add "$IP_finance/24"  dev nic0
    ip -n "${P}it"       addr add "$IP_it/24"       dev nic0
    ip -n "${P}dmz"      addr add "$IP_dmz/24"      dev nic0
    ip -n "${P}servers"  addr add "$IP_servers/24"  dev nic0
    ip -n "${P}mgmt"     addr add "$IP_mgmt/24"     dev nic0
    for ns in internet hr finance it dmz servers mgmt; do
        ip -n "${P}${ns}" link set nic0 up
    done
    ip -n "${P}internet" route add default via "$GW_internet"
    ip -n "${P}hr"       route add default via "$GW_users"
    ip -n "${P}finance"  route add default via "$GW_users"
    ip -n "${P}it"       route add default via "$GW_users"
    ip -n "${P}dmz"      route add default via "$GW_dmz"
    ip -n "${P}servers"  route add default via "$GW_servers"
    ip -n "${P}mgmt"     route add default via "$GW_mgmt"

    # 6) fw is the only router. Forwarding is ON only inside fw, not on the host.
    ip netns exec "${P}fw" sysctl -qw net.ipv4.ip_forward=1

    echo "=== Done: ${P}fw and its zones are up ==="
}

case "${1:-both}" in
    original) build_network "" ;;
    twin)     build_network "$TWIN_PREFIX" ;;
    both)     build_network ""; build_network "$TWIN_PREFIX" ;;
    *)        echo "Usage: $0 [original|twin|both]"; exit 1 ;;
esac
