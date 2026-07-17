#!/bin/bash
# g1-bridge: Computer-side network sharing setup
# Detects the internet-facing interface, creates an nmcli profile for the
# Pi's USB gadget, enables IP forwarding + NAT, and runs dnsmasq as DHCP
# so the G1 robot gets an IP automatically.
#
# Run this on the host computer (Linux, NetworkManager-based).

set -euo pipefail

PI_MAC="02:11:22:33:44:77"
CONNECTION_NAME="G1-Dongle"
USB_IP="10.0.0.1"
DHCP_RANGE_START="10.0.0.100"
DHCP_RANGE_END="10.0.0.200"
DNS_SERVER="8.8.8.8"

log() { echo "[g1-bridge] $*"; }

# Check root
if [[ $EUID -ne 0 ]]; then
    echo "Error: must be run as root (sudo)" >&2
    exit 1
fi

# Detect the internet-facing interface (the one with the default route)
detect_internet_iface() {
    local iface
    iface=$(ip route show default | awk '{print $5; exit}')
    if [[ -z "$iface" ]]; then
        log "Error: could not detect internet-facing interface"
        log "Available interfaces:"
        ip -o link show | awk -F': ' '{print "  " $2}'
        exit 1
    fi
    log "Detected internet interface: $iface"
    echo "$iface"
}

# Detect usb gadget interface (may be usb0, enx*, etc.)
detect_usb_iface() {
    local iface=""
    # Try usb0 first (standard name)
    if ip link show usb0 &>/dev/null; then
        iface="usb0"
    else
        # Look for interface with the Pi's MAC
        for dev in /sys/class/net/*; do
            local name=$(basename "$dev")
            local mac=$(cat "$dev/address" 2>/dev/null || true)
            if [[ "${mac,,}" == "${PI_MAC,,}" ]]; then
                iface="$name"
                break
            fi
        done
    fi
    if [[ -z "$iface" ]]; then
        log "Error: could not find USB gadget interface (is the Pi connected?)"
        exit 1
    fi
    log "Detected USB interface: $iface"
    echo "$iface"
}

# Check dependencies
for cmd in nmcli brctl; do
    if ! command -v "$cmd" &>/dev/null; then
        log "Installing missing dependency: $cmd"
        apt-get update -qq && apt-get install -y -qq network-manager bridge-utils dnsmasq 2>/dev/null || \
        dnf install -y NetworkManager bridge-utils dnsmasq 2>/dev/null || \
        pacman -S --noconfirm networkmanager bridge-utils dnsmasq 2>/dev/null || true
        break
    fi
done

INTERNET_IF=$(detect_internet_iface)

# Wait for USB interface to appear
log "Waiting for Pi USB interface..."
SECONDS=0
while ! USB_IF=$(detect_usb_iface 2>/dev/null) && [[ $SECONDS -lt 30 ]]; do
    sleep 1
done
if [[ -z "${USB_IF:-}" ]]; then
    log "Error: Pi USB interface did not appear within 30s"
    exit 1
fi

# Create or update NetworkManager profile
if nmcli connection show "$CONNECTION_NAME" &>/dev/null; then
    log "Profile '$CONNECTION_NAME' exists, updating..."
    nmcli connection modify "$CONNECTION_NAME" \
        ethernet.mac-address "$PI_MAC" \
        ipv4.method manual \
        ipv4.addresses "${USB_IP}/24" \
        connection.autoconnect yes
else
    log "Creating NetworkManager profile '$CONNECTION_NAME'..."
    nmcli connection add type ethernet ifname "*" \
        connection.id "$CONNECTION_NAME" \
        ethernet.mac-address "$PI_MAC" \
        ipv4.method manual \
        ipv4.addresses "${USB_IP}/24" \
        connection.autoconnect yes
fi

# Activate the profile
log "Activating $CONNECTION_NAME..."
nmcli connection up "$CONNECTION_NAME" 2>/dev/null || true

sleep 2

# Enable IP forwarding
log "Enabling IP forwarding..."
sysctl -w net.ipv4.ip_forward=1 >/dev/null

# Persist forwarding
if ! grep -q "net.ipv4.ip_forward=1" /etc/sysctl.conf 2>/dev/null; then
    echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
fi

# Set up NAT (masquerade) — remove old rule first, then add
log "Configuring NAT: $INTERNET_IF <-> $USB_IF..."
iptables -t nat -D POSTROUTING -o "$INTERNET_IF" -j MASQUERADE 2>/dev/null || true
iptables -t nat -A POSTROUTING -o "$INTERNET_IF" -j MASQUERADE

# Allow forwarding between USB and internet
iptables -D FORWARD -i "$USB_IF" -o "$INTERNET_IF" -j ACCEPT 2>/dev/null || true
iptables -D FORWARD -i "$INTERNET_IF" -o "$USB_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || true
iptables -A FORWARD -i "$USB_IF" -o "$INTERNET_IF" -j ACCEPT
iptables -A FORWARD -i "$INTERNET_IF" -o "$USB_IF" -m state --state RELATED,ESTABLISHED -j ACCEPT

# Set up dnsmasq for DHCP on the USB interface
log "Configuring DHCP server (dnsmasq) on $USB_IF..."
pkill dnsmasq 2>/dev/null || true

cat > /tmp/g1-bridge-dnsmasq.conf <<EOF
interface=$USB_IF
bind-interfaces
dhcp-range=${DHCP_RANGE_START},${DHCP_RANGE_END},255.255.255.0,24h
dhcp-option=option:router,${USB_IP}
dhcp-option=option:dns-server,${DNS_SERVER}
log-dhcp
EOF

dnsmasq --conf-file=/tmp/g1-bridge-dnsmasq.conf --no-daemon &
DNSMASQ_PID=$!
sleep 1

if kill -0 "$DNSMASQ_PID" 2>/dev/null; then
    log "dnsmasq running (PID $DNSMASQ_PID)"
else
    log "Error: dnsmasq failed to start"
    exit 1
fi

log "============================================="
log "  G1 Bridge is active!"
log "  Computer IP: $USB_IP"
log "  DHCP range:  $DHCP_RANGE_START - $DHCP_RANGE_END"
log "  NAT:         $USB_IF -> $INTERNET_IF"
log "============================================="
log ""
log "The G1 robot should get an IP automatically via DHCP."
log "Test with: ping 10.0.0.x  (where x is the G1's assigned IP)"
log "To remove: sudo ./computer-teardown.sh"
