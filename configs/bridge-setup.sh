#!/bin/bash
# g1-bridge: Pi-side network bridge setup
# Creates a bridge (br0) combining usb0 (USB gadget) and eth0 (to G1 robot)
# so traffic flows transparently between the computer and the G1.
#
# Run this on the Raspberry Pi 4B after boot.
# Can be run manually or installed as a systemd service (see g1-bridge.service).

set -euo pipefail

BRIDGE_IF="br0"
USB_IF="usb0"
ETH_IF="eth0"
BRIDGE_IP="10.0.0.2"
BRIDGE_CIDR="${BRIDGE_IP}/24"

log() { echo "[g1-bridge] $*"; }

# Check root
if [[ $EUID -ne 0 ]]; then
    echo "Error: must be run as root (sudo)" >&2
    exit 1
fi

# Wait for usb0 to appear (USB gadget may take a few seconds after cable plug)
wait_for_interface() {
    local iface="$1" timeout="${2:-30}"
    local elapsed=0
    while ! ip link show "$iface" &>/dev/null; do
        if [[ $elapsed -ge $timeout ]]; then
            log "Error: $iface did not appear within ${timeout}s"
            exit 1
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    log "Interface $iface is up"
}

log "Waiting for interfaces..."
wait_for_interface "$USB_IF" 30
wait_for_interface "$ETH_IF" 30

# Install bridge utilities if missing
if ! command -v brctl &>/dev/null && ! command -v ip &>/dev/null; then
    log "Installing bridge-utils..."
    apt-get update -qq && apt-get install -y -qq bridge-utils iproute2
fi

# Tear down existing bridge if it exists (idempotent)
if ip link show "$BRIDGE_IF" &>/dev/null; then
    log "Bridge $BRIDGE_IF already exists, tearing down for reconfiguration..."
    ip link set "$BRIDGE_IF" down 2>/dev/null || true
    brctl delbr "$BRIDGE_IF" 2>/dev/null || true
    ip link del "$BRIDGE_IF" 2>/dev/null || true
fi

# Create bridge
log "Creating bridge $BRIDGE_IF..."
ip link add name "$BRIDGE_IF" type bridge
ip addr add "$BRIDGE_CIDR" dev "$BRIDGE_IF" 2>/dev/null || true

# Add interfaces to bridge (strip IPs first — bridge handles addressing)
for iface in "$USB_IF" "$ETH_IF"; do
    ip addr flush dev "$iface" 2>/dev/null || true
    ip link set "$iface" up
    brctl addif "$BRIDGE_IF" "$iface" 2>/dev/null || \
        ip link set "$iface" master "$BRIDGE_IF"
done

# Bring up bridge
ip link set "$BRIDGE_IF" up

# Enable IP forwarding
sysctl -w net.ipv4.ip_forward=1 >/dev/null

log "Bridge $BRIDGE_IF is active: $USB_IF + $ETH_IF -> $BRIDGE_CIDR"
log "Forwarding enabled. Waiting for upstream DHCP or connectivity..."
