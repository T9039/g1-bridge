# G1 Bridge: USB-Ethernet Network Bridge for Unitree G1

G1 Bridge turns a Raspberry Pi 4B into a transparent network bridge between your host computer and a Unitree G1 robot. It frees up your computer's ethernet port for internet access while still giving the G1 full network connectivity (and internet) through the Pi over USB-C.

---

## Features

* **Transparent Bridge:** The Pi transparently forwards all traffic between the USB gadget interface (computer) and its physical ethernet port (G1). No routing, no NAT on the Pi — just a clean Layer 2 bridge.
* **Zero-Touch DHCP:** The computer runs a DHCP server on the USB link. Plug in the cable, and the G1 gets an IP address automatically.
* **Internet Sharing:** The computer NATs its internet connection to the Pi bridge, so the G1 gets full internet access through the USB link.
* **Bidirectional Access:** The computer can reach the G1 (SSH, ROS, etc.), and the G1 can reach the internet — all through a single USB-C cable to the Pi.
* **Idempotent Scripts:** Both setup scripts are safe to re-run. They tear down existing configuration before re-applying.

---

## Hardware Requirements

| Device | Role | Notes |
|--------|------|-------|
| **Raspberry Pi 4B** | Bridge | USB-C OTG for computer link, ethernet for G1 link |
| **Host PC** | Internet source + DHCP | Any Linux PC with NetworkManager and two network interfaces |
| **Unitree G1** | Robot | Connects to Pi via ethernet |
| **USB-C Cable** | Computer ↔ Pi | Must support data (not charge-only) |
| **Ethernet Cable** | Pi ↔ G1 | Standard Cat5e/Cat6 |
| **Ethernet Cable** | Computer ↔ Router/Internet | For the computer's internet connection |

---

## Architecture

```
Internet ←──eth0──→ Computer ←──USB-C──→ Raspberry Pi 4B ←──eth0──→ G1 Robot
  (router)      usb0: 10.0.0.1        br0: 10.0.0.2         eth0: DHCP
                  (NAT + DHCP)         (transparent bridge)   (10.0.0.x)
```

1. The Pi's USB-C port appears as a USB Ethernet adapter to the computer (`g_ether` gadget mode).
2. The computer assigns `10.0.0.1` to this interface via NetworkManager.
3. The Pi bridges `usb0` (USB gadget) and `eth0` (physical ethernet to G1) into `br0`.
4. The computer runs `dnsmasq` on the USB interface, serving DHCP to the G1.
5. The computer NATs traffic from the bridge subnet to its internet-facing interface.
6. The G1 gets `10.0.0.x`, gateway `10.0.0.1`, and has full internet access.

---

## Software Dependencies

### Host PC
* `networkmanager` — Network configuration
* `dnsmasq` — DHCP server
* `iptables` — NAT/firewall rules
* `bridge-utils` — Bridge utilities (for diagnostics)

### Raspberry Pi
* `iproute2` — Network configuration (usually pre-installed)
* `bridge-utils` — Bridge utilities

---

## Step 1: Raspberry Pi USB Gadget Mode

Configure the Pi's kernel to act as a USB Ethernet adapter.

### 1.1 — Spoof the MAC Address

Open `/boot/cmdline.txt`. **CRITICAL: This file must remain one single continuous line.** Add a space at the very end and append:

```
modules-load=dwc2,g_ether g_ether.host_addr=02:11:22:33:44:77 g_ether.dev_addr=02:11:22:33:44:88
```

[`configs/cmdline.txt`](configs/cmdline.txt)

* `dwc2` — USB OTG driver (enables gadget mode on Pi 4's USB-C port)
* `g_ether` — USB Ethernet Gadget driver (makes the Pi appear as a USB Ethernet dongle)
* `host_addr` / `dev_addr` — Fixed MAC addresses so NetworkManager can reliably identify the connection

---

## Step 2: Raspberry Pi Network Bridge

The bridge script combines `usb0` (computer link) and `eth0` (G1 link) into a transparent bridge.

### 2.1 — Install the bridge script

```bash
sudo cp configs/bridge-setup.sh /usr/local/bin/g1-bridge-setup.sh
sudo chmod +x /usr/local/bin/g1-bridge-setup.sh
```

### 2.2 — Install the systemd service (optional, for auto-start)

```bash
sudo cp configs/g1-bridge.service /etc/systemd/system/g1-bridge.service
sudo systemctl daemon-reload
sudo systemctl enable g1-bridge.service
```

### 2.3 — Test manually

```bash
sudo g1-bridge-setup.sh
```

You should see:
```
[g1-bridge] Interface usb0 is up
[g1-bridge] Interface eth0 is up
[g1-bridge] Creating bridge br0...
[g1-bridge] Bridge br0 is active: usb0 + eth0 -> 10.0.0.2/24
[g1-bridge] Forwarding enabled.
```

---

## Step 3: Host PC Network Configuration

Run the computer setup script. It auto-detects your internet interface and sets everything up.

### 3.1 — Install dependencies

```bash
sudo apt install network-manager dnsmasq iptables bridge-utils
```

### 3.2 — Run the setup script

```bash
sudo ./configs/computer-setup.sh
```

The script will:
1. Detect your internet-facing interface automatically
2. Wait for the Pi's USB interface to appear
3. Create a NetworkManager profile locked to the Pi's MAC (`02:11:22:33:44:77`)
4. Assign `10.0.0.1/24` to the USB interface
5. Enable IP forwarding and NAT
6. Start `dnsmasq` for DHCP (range `10.0.0.100-200`)

You should see:
```
[g1-bridge] Detected internet interface: eth0
[g1-bridge] Detected USB interface: usb0
[g1-bridge] Creating NetworkManager profile 'G1-Dongle'...
[g1-bridge] Enabling IP forwarding...
[g1-bridge] Configuring NAT: eth0 <-> usb0...
[g1-bridge] Configuring DHCP server (dnsmasq) on usb0...
[g1-bridge] dnsmasq running (PID 12345)
[g1-bridge] =============================================
[g1-bridge]   G1 Bridge is active!
[g1-bridge]   Computer IP: 10.0.0.1
[g1-bridge]   DHCP range:  10.0.0.100 - 10.0.0.200
[g1-bridge]   NAT:         usb0 -> eth0
[g1-bridge] =============================================
```

---

## Step 4: G1 Robot Configuration

The G1's ethernet interface should be set to DHCP (or leave it as default — most robots ship with DHCP enabled).

If you need to set a static IP instead:
* IP: `10.0.0.10` (or any address in `10.0.0.x` except `10.0.0.1`)
* Gateway: `10.0.0.1`
* DNS: `8.8.8.8`

### Verify connectivity

```bash
# From the computer, find the G1's IP:
arp -a | grep 10.0.0

# Ping the G1:
ping 10.0.0.x

# SSH into the G1:
ssh user@10.0.0.x
```

---

## Daily Usage

1. Connect the ethernet cable from the Pi to the G1.
2. Connect the USB-C cable from the Pi to the computer.
3. Wait ~10 seconds for the bridge to initialize and DHCP to assign an IP.
4. The G1 now has network access and internet through the computer.

**To disconnect:** Simply unplug the USB-C cable. The computer cleans up automatically.

---

## Teardown

To remove all configuration from the computer:

```bash
sudo ./configs/computer-teardown.sh
```

This removes the NetworkManager profile, iptables rules, and stops dnsmasq.

---

## Troubleshooting

### Pi's USB interface doesn't appear on the computer
* Verify `/boot/cmdline.txt` has the `modules-load=dwc2,g_ether` line (single line, no line breaks).
* Try a different USB-C cable (some cables are charge-only).
* Check `dmesg | tail` on the computer for USB connection events.

### G1 doesn't get an IP address
* Verify dnsmasq is running: `ps aux | grep dnsmasq`
* Check logs: `journalctl -u g1-bridge` or run the bridge script manually with verbose output.
* Verify the bridge is up on the Pi: `ip addr show br0`

### G1 gets an IP but can't reach the internet
* Check NAT rules: `sudo iptables -t nat -L -v`
* Verify IP forwarding: `cat /proc/sys/net/ipv4/ip_forward` (should be `1`)
* Test from the computer: `ping -I usb0 8.8.8.8`

### Computer loses internet when Pi is plugged in
* The script auto-detects your internet interface and only NATs from `usb0` to that interface. If detection is wrong, you may need to specify the interface manually in `computer-setup.sh`.
* Check that your default route is still on the correct interface: `ip route show`

---

## Repository Structure

| File | Purpose |
|------|---------|
| [`configs/cmdline.txt`](configs/cmdline.txt) | Pi boot params — USB gadget mode + MAC spoof |
| [`configs/bridge-setup.sh`](configs/bridge-setup.sh) | Pi — creates network bridge (usb0 + eth0) |
| [`configs/g1-bridge.service`](configs/g1-bridge.service) | Pi — systemd service for auto-start |
| [`configs/computer-setup.sh`](configs/computer-setup.sh) | Computer — nmcli + NAT + DHCP |
| [`configs/computer-teardown.sh`](configs/computer-teardown.sh) | Computer — clean removal |

---

## External References

- [Linux USB Ethernet Gadget](https://www.kernel.org/doc/html/latest/usb/gadget_ether.html)
- [Raspberry Pi USB Gadget Mode](https://www.raspberrypi.com/documentation/computers/configuration.html#usb-tricks)
- [NetworkManager nmcli](https://networkmanager.dev/docs/api/latest/)
- [dnsmasq man page](https://thekelleys.org.uk/dnsmasq/doc.html)
- [Linux Bridge with iproute2](https://www.kernel.org/doc/html/latest/networking/bridge.html)
