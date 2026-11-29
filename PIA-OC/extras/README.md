# PIA-OC Extras & Hardware Troubleshooting Notes

Optional link-recovery automation and device-specific diagnostics for the `PIA-OC` toolkit.

---

## 1. Generic Link-Recovery Dispatcher (`99-pia-oc-route`)

When a physical interface briefly drops carrier (link flap) or renews its DHCP lease while `PIA-OC` is active, the Linux kernel flushes routes attached to that interface—including the `/32` bypass route to the Shadowsocks entry bridge. Without that `/32` route, outbound `sslocal` packets loop back into `tun0` and stall the tunnel (i.e. freezes all outbound traffic in a routing loop).

`99-pia-oc-route` is **device-agnostic** (`$IFACE` is supplied dynamically by NetworkManager) and automatically re-pins the active bridge `/32` route and `tun0` DNS lock whenever any physical interface comes back `up` or completes `dhcp4-change`.

### Installation
```bash
sudo cp 99-pia-oc-route /etc/NetworkManager/dispatcher.d/99-pia-oc-route
sudo chmod 755 /etc/NetworkManager/dispatcher.d/99-pia-oc-route
sudo restorecon -v /etc/NetworkManager/dispatcher.d/99-pia-oc-route
```

---

## 2. Monitoring Upstream `keepalive 10 30` Recovery

`PIA-OC-Template.ovpn` includes `keepalive 10 30` so OpenVPN sends encrypted control-channel pings every 10 seconds and automatically reconnects (`--ping-restart`) if an upstream Shadowsocks TCP `:443` stream stalls silently for 30 seconds.

* **Watch live self-healing events:**
  ```bash
  tail -f /var/log/openvpn-pia.log | grep -E "ping-restart|Initialization Sequence Completed|TLS"
  ```
* **Verify 10-second keepalive pulses on `tun0` while idle:**
  ```bash
  sudo tcpdump -ni tun0 -c 6
  ```
* **Persistent Drop Logging (Optional):** Set `LOG_SS_DROPS=true` at the top of `../OpenVPN-OC-up.sh` to enable verbose `sslocal` logging and record timestamped upstream drops to `/var/log/pia-ss-drops.log`.

---

## 3. Known NIC Hardware Issues & Fixes

### A. Intel Ethernet Connection I219-V / I217-LM (`e1000e`) — 802.3az (EEE) Link Flaps

* **Symptom:** Intermittent 2–6 second physical carrier drops (`NIC Link is Down` followed immediately by `NIC Link is Up 1000 Mbps Full Duplex`) with **zero** cable/CRC errors (`rx_crc_errors: 0`), triggered when paired with switches or routers that do not advertise IEEE 802.3az Energy-Efficient Ethernet (EEE).
* **1. Identification (Chipset, Driver & Current EEE State):**
  ```bash
  # Replace yourIFACE with your active interface name (check via: ip -brief link)
  IFACE="yourIFACE"
  lspci -nnk | grep -A 3 -i ethernet
  ethtool -i "$IFACE" | grep -E "driver|version|firmware"
  ethtool --show-eee "$IFACE"
  ```
* **2. Historical Kernel Log Check (Across All Saved Boots):**
  ```bash
  journalctl _TRANSPORT=kernel --no-pager | grep "${IFACE}: NIC Link is Down"
  ```
* **3. Fix (Disable 802.3az EEE Now & Persist via `systemd`):**
  ```bash
  sudo ethtool --set-eee "$IFACE" eee off

  sudo tee /etc/systemd/system/disable-eee@.service > /dev/null << 'EOF'
  [Unit]
  Description=Disable 802.3az Energy-Efficient Ethernet (EEE) on %i
  After=network-pre.target
  Wants=network-pre.target

  [Service]
  Type=oneshot
  ExecStart=/usr/sbin/ethtool --set-eee %i eee off
  RemainAfterExit=yes

  [Install]
  WantedBy=multi-user.target
  EOF

  sudo systemctl daemon-reload
  sudo systemctl enable --now "disable-eee@${IFACE}.service"
  ```
* **4. Follow-On Verification:**
  ```bash
  ethtool --show-eee "$IFACE" | grep "EEE status"
  # Expected output: EEE status: disabled
  ```

---

### B. Other Common Linux NIC Chipsets

> **Note:** Unlike the verified Intel `I219-V` (`e1000e`) case above, the entries below summarize commonly reported issues and mitigations gathered from Linux networking forums and bug trackers. Behavior varies by kernel version, NIC firmware revision, and switch hardware—review each command carefully and test on your system before applying persistent changes.

| NIC Chipset / Family | Linux Driver | Known Issue & Symptom | Identification & Mitigation |
| :--- | :--- | :--- | :--- |
| **Intel I225-V / I226-V** (2.5GbE onboard motherboards) | `igc` | Intermittent link drops, packet loss, or speed downgrades (`2500Mb/s` → `100Mb/s`) with EEE or PCIe ASPM enabled. | **Check:** `ethtool -i $IFACE` (`driver: igc`)<br>**Fix:** Disable EEE (`ethtool --set-eee $IFACE eee off`) and test `pcie_aspm=off` if NIC NVM firmware is older than rev `03`. |
| **Realtek RTL8111 / RTL8168 / RTL8125** (1GbE & 2.5GbE) | `r8169` | Silent RX/TX stalls under sustained VPN throughput or after suspend/resume. | **Check:** `ethtool -i $IFACE` (`driver: r8169`)<br>**Fix:** Disable EEE (`ethtool --set-eee $IFACE eee off`) and test disabling TSO/GSO (`ethtool -K $IFACE tso off gso off`) or using vendor `r8168`/`r8125` DKMS drivers. |
| **Intel Wi-Fi (AX200 / AX210 / BE200)** | `iwlwifi` | Aggressive Wi-Fi power saving (`power_save=1`) causes latency spikes and periodic TCP `443` Shadowsocks stalls during brief idle pauses. | **Check:** `iw dev $IFACE get power_save`<br>**Fix:** Disable Wi-Fi power save (`nmcli connection modify <conn> 802-11-wireless.powersave 2` or `iw dev $IFACE set power_save off`). |

