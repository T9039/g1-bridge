#!/bin/bash
# g1-bridge: Computer-side teardown
# Removes all configuration created by computer-setup.sh

set -euo pipefail

CONNECTION_NAME="G1-Dongle"

log() { echo "[g1-bridge] $*"; }

if [[ $EUID -ne 0 ]]; then
    echo "Error: must be run as root (sudo)" >&2
    exit 1
fi

log "Tearing down G1 bridge configuration..."

# Stop dnsmasq
pkill -f "g1-bridge-dnsmasq" 2>/dev/null || true
pkill dnsmasq 2>/dev/null || true
rm -f /tmp/g1-bridge-dnsmasq.conf
log "Stopped dnsmasq"

# Remove iptables NAT and forwarding rules
iptables -t nat -D POSTROUTING -o "$(ip route show default | awk '{print $5; exit}')" -j MASQUERADE 2>/dev/null || true

for iface in usb0 enx*; do
    iptables -D FORWARD -i "$iface" -o "$(ip route show default | awk '{print $5; exit}')" -j ACCEPT 2>/dev/null || true
    iptables -D FORWARD -i "$(ip route show default | awk '{print $5; exit}')" -o "$iface" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
done
log "Removed iptables rules"

# Remove NetworkManager profile
if nmcli connection show "$CONNECTION_NAME" &>/dev/null; then
    nmcli connection delete "$CONNECTION_NAME"
    log "Deleted NetworkManager profile '$CONNECTION_NAME'"
fi

log "G1 bridge teardown complete."
