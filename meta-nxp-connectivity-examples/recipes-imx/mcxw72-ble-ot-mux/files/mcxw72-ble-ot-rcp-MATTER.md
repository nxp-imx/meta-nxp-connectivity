# MCXW72 BLE + OpenThread RCP RFP: systemd, Thread and Matter

This file describes the systemd services, the backbone interface, the
persistent Thread network and Matter commissioning and control.
Build, wiring, `muxd` and manual start-up are described in
[mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md). Firmware update is described in [mcxw72-ble-ot-rcp-OTA.md](mcxw72-ble-ot-rcp-OTA.md).

## Table of Contents

- [systemd Services](#systemd-services)
  - [Deployment of the systemd files](#deployment-of-the-systemd-files)
- [Backbone Interface](#backbone-interface)
- [Thread Network Configuration](#thread-network-configuration)
- [Matter Commissioning and Control](#matter-commissioning-and-control)

## systemd Services

The `mcxw72-ble-ot-mux` recipe installs the following units. They replace
the manual start of `muxd`, `btattach` and `otbr-agent`.

| Unit | Role |
|---|---|
| `mcxw72.target` | Groups the five services, enabled at boot (`multi-user.target`) |
| `mcxw72-backbone.service` | Runs `mcxw72_backbone_up.sh`: selects Ethernet or Wi-Fi as `otbr-agent` backbone. Started before `otbr-agent`. Not stopped by `systemctl stop mcxw72.target` |
| `mcxw72-muxd.service` | `muxd --uart $MCXW72_UART --baud $MCXW72_BAUD $MUXD_OPTS --link-dir /run/mcxw72`. Ready when `/run/mcxw72/ready` exists. Restarted on failure, except on a version mismatch (exit code 3) or an unexpected NBU firmware with `--strict-nbu` (exit code 4) |
| `mcxw72-btattach.service` | `btattach -B /run/mcxw72/ble -P h4` (`hci0`) |
| `mcxw72-otbr.service` | `otbr-agent` on `spinel+hdlc+uart:///run/mcxw72/thread?uart-baudrate=921600` |
| `mcxw72-thread.service` | Runs `mcxw72_thread_up.sh` once `otbr-agent` is up: Thread network bring-up |

`mcxw72-btattach`, `mcxw72-otbr` and `mcxw72-thread` are bound to
`mcxw72-muxd`: when `muxd` stops, they stop too. `mcxw72-backbone` is
started with `mcxw72.target` but stays up when the target is stopped, so an
SSH session is not cut. Stop it with `systemctl stop mcxw72-backbone`.

```bash
systemctl start mcxw72.target      # start everything
systemctl stop mcxw72.target       # stop everything (before mcxw_isp)
systemctl restart mcxw72.target
systemctl status mcxw72-muxd mcxw72-btattach mcxw72-otbr mcxw72-thread
journalctl -u mcxw72-muxd -u mcxw72-thread -b
systemctl disable mcxw72.target    # no start at boot
```

Settings are in `/etc/default/mcxw72`:

| Variable | Default | Description |
|---|---|---|
| `ETH_IFS` | `eth0 eth1` | Ethernet interfaces tried as backbone, in order |
| `ETH_WAIT` | `10` | Wait for the Ethernet IPv4 address, in seconds |
| `ETH_DHCP` | `no` | `yes` starts `udhcpc` on Ethernet if the system gives no address |
| `WIFI_IF` | `mlan0` | Wi-Fi interface |
| `WIFI_MOD_PARA` | `/lib/firmware/nxp/wifi_mod_para_IWxxx.conf` | `moal` module parameters file |
| `WPA_CONF` | `/etc/mcxw72/wpa_supplicant.conf` | `wpa_supplicant` configuration |
| `WIFI_WAIT` | `30` | Wait for the Wi-Fi IPv4 address, in seconds |
| `WIFI_POWER_SAVE` | `off` | Wi-Fi power save, set after the association. `off` avoids about 330 ms of latency per BDX block during a Matter OTA transfer |
| `MCXW72_UART` | `/dev/ttyLP4` | Mux UART to the MCXW72 |
| `MCXW72_BAUD` | `921600` | Mux baud rate |
| `MUXD_OPTS` | `--sched 3` | Extra `muxd` options |
| `MCXW72_RUN_DIR` | `/run/mcxw72` | PTY links published by `muxd` |
| `OTBR_AGENT` | `otbr-agent-iwxxx` | OpenThread border router agent |
| `OTBR_DEBUG` | `6` | `otbr-agent -d` log level |
| `OTBR_THREAD_IF` | `wpan0` | Thread interface |
| `OTBR_BACKBONE_IF` | `auto` | Backbone interface (also used for TREL): `auto` (Ethernet if plugged, otherwise Wi-Fi), or an interface name to force it |
| `OT_CTL` | `ot-ctl-iwxxx` | `ot-ctl` client matching `OTBR_AGENT` |
| `THREAD_CONF` | `/etc/mcxw72/thread.conf` | Thread network parameters |
| `THREAD_DATASET` | `/etc/mcxw72/thread-dataset.hex` | Saved active dataset |
| `THREAD_CONF_SUM` | `/etc/mcxw72/thread.conf.md5` | MD5 of `thread.conf` at the last full sequence |

Run `systemctl restart mcxw72.target` after a change.

### Deployment of the systemd files

The `mcxw72-ble-ot-mux` recipe installs these files automatically
(`do_install`, `inherit systemd`,
`SYSTEMD_SERVICE = "mcxw72.target mcxw72-backbone.service"`,
enabled at boot). The manual deployment below is only needed on an i.MX93
image built without the recipe, or to test a change without rebuilding the
image. Source files: `sources/meta-nxp-connectivity/meta-nxp-connectivity-examples/recipes-imx/mcxw72-ble-ot-mux/files/systemd/`. `muxd`
and `mcxw_isp` are built on the i.MX93 and installed in `/usr/sbin/` (see
"Build muxd" in
[mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md)).

| Source file | Location on the i.MX93 | Mode |
|---|---|---|
| `muxd`, `mcxw_isp` | `/usr/sbin/` | 0755 |
| `systemd/mcxw72_thread_up.sh`, `systemd/mcxw72_backbone_up.sh` | `/usr/sbin/` | 0755 |
| `systemd/mcxw72.target`, `systemd/mcxw72-*.service` | `/lib/systemd/system/` (`${systemd_system_unitdir}`; `/etc/systemd/system/` for a local override) | 0644 |
| `systemd/mcxw72.default` | `/etc/default/mcxw72` | 0644 |
| `systemd/thread.conf` | `/etc/mcxw72/thread.conf` (directory `/etc/mcxw72` mode 0700) | 0600 |
| `systemd/wpa_supplicant.conf` | `/etc/mcxw72/wpa_supplicant.conf` | 0600 |

The units call `/usr/sbin/muxd`, `/usr/sbin/mcxw72_thread_up.sh` and
`/usr/sbin/mcxw72_backbone_up.sh` with
absolute paths and read `/etc/default/mcxw72`: keep these locations.

```bash
imx93_ip=192.168.1.207
cd sources/meta-nxp-connectivity/meta-nxp-connectivity-examples/recipes-imx/mcxw72-ble-ot-mux/files
scp systemd/mcxw72_thread_up.sh systemd/mcxw72_backbone_up.sh root@$imx93_ip:/usr/sbin/
scp systemd/mcxw72.target systemd/mcxw72-*.service root@$imx93_ip:/lib/systemd/system/
scp systemd/mcxw72.default root@$imx93_ip:/etc/default/mcxw72
ssh root@$imx93_ip 'install -d -m 0700 /etc/mcxw72'
scp systemd/thread.conf root@$imx93_ip:/etc/mcxw72/thread.conf
scp systemd/wpa_supplicant.conf root@$imx93_ip:/etc/mcxw72/wpa_supplicant.conf
```

On the i.MX93, in the directory where `muxd` and `mcxw_isp` were built:

```bash
install -m 0755 muxd mcxw_isp /usr/sbin/
chmod 0755 /usr/sbin/mcxw72_thread_up.sh /usr/sbin/mcxw72_backbone_up.sh
chmod 0644 /lib/systemd/system/mcxw72.target /lib/systemd/system/mcxw72-*.service
chmod 0600 /etc/mcxw72/thread.conf /etc/mcxw72/wpa_supplicant.conf
systemctl disable --now wifi-bt-15-4-bringup.service
systemctl daemon-reload
systemctl enable mcxw72-backbone.service
systemctl enable --now mcxw72.target
```

Run `systemctl daemon-reload` after every change of a unit file. When the
recipe is installed, edits of `/etc/default/mcxw72`,
`/etc/mcxw72/thread.conf` and `/etc/mcxw72/wpa_supplicant.conf` are kept
across package upgrades (`CONFFILES`).

## Backbone Interface

`mcxw72-backbone.service` runs `/usr/sbin/mcxw72_backbone_up.sh`, which
selects the `otbr-agent` backbone interface (`-B` and `trel://`) before
`otbr-agent` starts. With `OTBR_BACKBONE_IF=auto` (default):

1. **Ethernet**: each interface of `$ETH_IFS` is set up. The first one with
   a cable plugged (carrier) and an IPv4 address within `$ETH_WAIT` seconds
   is used. Wi-Fi is not started. The Ethernet address comes from the system
   network configuration; set `ETH_DHCP=yes` to start `udhcpc` if the
   system gives no address.
2. **Wi-Fi**, if no Ethernet interface is usable:
   - loads `mlan.ko` and `moal.ko` (with `mod_para=$WIFI_MOD_PARA`) if they
     are not loaded yet;
   - waits for `$WIFI_IF` and sets it up;
   - starts `wpa_supplicant` with `$WPA_CONF`;
   - starts `udhcpc` in the background (it renews the lease) and waits up to
     `$WIFI_WAIT` seconds for an IPv4 address. Without an address the
     service fails.

Set `OTBR_BACKBONE_IF` to an interface name (`eth0`, `mlan0`) to force it.
The selection is made at start: plugging or unplugging the cable later does
not change the backbone. Run `systemctl restart mcxw72-backbone mcxw72.target`
to select it again.

The selected interface is written to `/run/mcxw72-backbone`:

```bash
cat /run/mcxw72-backbone
journalctl -u mcxw72-backbone -b
```

```text
mcxw72_backbone_up: backbone eth0, 192.168.1.207/24
```

For Wi-Fi, set the access point in `/etc/mcxw72/wpa_supplicant.conf` (mode
0600), then restart the service:

```text
network={
    ssid="YOUR_SSID"
    psk="YOUR_PASSPHRASE"
    key_mgmt=WPA-PSK
}
```

```bash
systemctl restart mcxw72-backbone mcxw72.target
ip -4 addr show mlan0
```

`btnxpuart` is not loaded: BLE is provided by the MCXW72 (`hci0`), and the
i.MX93 device tree of this package has no IW612 Bluetooth node.

`mcxw72-backbone.service` replaces `wifi-bt-15-4-bringup.service`. Both
start `wpa_supplicant` on `mlan0`: disable the old service.

```bash
systemctl disable --now wifi-bt-15-4-bringup.service
```

## Thread Network Configuration

`mcxw72-thread.service` runs `/usr/sbin/mcxw72_thread_up.sh`, which brings
the node up on the Thread network described in `/etc/mcxw72/thread.conf`
(mode 0600, it contains the network key).

At start, the script compares the active dataset of `otbr-agent`
(`dataset active -x`) with `/etc/mcxw72/thread-dataset.hex`, and the MD5 of
`thread.conf` with `/etc/mcxw72/thread.conf.md5`.

If both are unchanged (normal boot or restart), the script only runs
`ifconfig up` and `thread start`. `otbr-agent` keeps its frame counters and
key sequence from its persistent storage, so the Thread devices accept its
frames and stay on the network without a power cycle.

Otherwise (first boot, or `thread.conf` changed), the full sequence runs:

1. `factoryreset`;
2. `extaddr`, then the dataset fields `channel`, `panid`, `extpanid`,
   `networkname`, `networkkey`, `channelmask`, `securitypolicy`,
   `wakeupchannel`, `meshlocalprefix`, `pskc`, `activetimestamp`;
3. `mode`, `dataset commit active`;
4. the full active dataset is saved to `/etc/mcxw72/thread-dataset.hex` and
   the MD5 of `thread.conf` to `/etc/mcxw72/thread.conf.md5` (mode 0600);
5. `ifconfig up`, `thread start`.

In both cases the script then waits up to 60 s for the `leader`, `router`
or `child` state. `journalctl -u mcxw72-thread` shows `(resumed)` or
`(full)`.

To change the network, edit `thread.conf` and run
`systemctl restart mcxw72.target`. After a full sequence, the Thread devices
already on the network must be power cycled or commissioned again.
`thread-dataset.hex` can also be used to configure another border router
with `dataset set active <hex>`.

Default `thread.conf`:

```text
activetimestamp=1
channel=17
wakeupchannel=20
channelmask=0x7fff800
extpanid=BEEF0811CAFE1972
meshlocalprefix=FD00:3333:DEAD:4444::
networkkey=00112233445566778899deadcafebeef
networkname=OTMcxw72iMX93
panid=0xface
pskc=6fd1bc2f95e751030357b1f50ce1d83a
securitypolicy="3600 onrc"
extaddr=DEADBEEFCAFE1111
mode=rdn
```

Change at least `networkkey`, `pskc`, `extpanid` and `extaddr` for a
product: the default values are public.

Check the state:

```bash
systemctl status mcxw72-thread
ot-ctl-iwxxx state
ot-ctl-iwxxx dataset active
ifconfig wpan0
```

## Matter Commissioning and Control

`chip-tool` on the i.MX93 commissions a Matter device over BLE onto the
Thread network of the border router, then controls it. Prerequisites:
`mcxw72.target` active, `hciconfig hci0` UP RUNNING, `ot-ctl-iwxxx state`
`leader` or `router`.

By default `chip-tool` stores its fabric credentials in `/tmp`, which is
cleared at every reboot of the i.MX93: after a reboot `chip-tool` creates a
new fabric and can no longer control the devices commissioned before. Use a
persistent storage directory on every `chip-tool` command:

```bash
mkdir -p /var/lib/chip-tool
```

Commission a device. Set the node ID, then the discriminator and setup
passcode of the device (values of the example device below):

```bash
nodeId=2
discriminator=952
passcode=64359442
dataset=$(ot-ctl-iwxxx dataset active -x | head -n 1 | tr -d '\r')
chip-tool pairing ble-thread $nodeId hex:$dataset \
    $passcode $discriminator --bypass-attestation-verifier true \
    --storage-directory /var/lib/chip-tool
```

`ot-ctl-iwxxx` ends its lines with a carriage return: `tr -d '\r'` removes
it, otherwise `chip-tool` rejects the dataset (`Odd number of characters`).

Control the device (endpoint 1):

```bash
chip-tool onoff toggle $nodeId 1 --storage-directory /var/lib/chip-tool
chip-tool onoff read on-off $nodeId 1 --storage-directory /var/lib/chip-tool
```

Read and write attributes:

```bash
chip-tool basicinformation read vendor-name $nodeId 0 --storage-directory /var/lib/chip-tool
chip-tool basicinformation read software-version-string $nodeId 0 --storage-directory /var/lib/chip-tool
chip-tool basicinformation write node-label mcxw72-light $nodeId 0 --storage-directory /var/lib/chip-tool
chip-tool basicinformation read node-label $nodeId 0 --storage-directory /var/lib/chip-tool
```

Large reads. The answer is split into several Thread frames:

```bash
chip-tool descriptor read parts-list $nodeId 0 --storage-directory /var/lib/chip-tool
chip-tool descriptor read server-list $nodeId 1 --storage-directory /var/lib/chip-tool
chip-tool any read-by-id 0xFFFFFFFF 0xFFFFFFFF $nodeId 0xFFFF --storage-directory /var/lib/chip-tool
```

The last command reads every attribute of every cluster on every endpoint
(wildcard read).

Fast reads. In interactive mode, `chip-tool` keeps the CASE session open
between commands, so the reads follow each other without a new session
set-up:

```bash
chip-tool interactive start --storage-directory /var/lib/chip-tool
```

Then, at the `>>>` prompt (replace `2` with the node ID):

```text
onoff read on-off 2 1
onoff toggle 2 1
onoff read on-off 2 1
any read-by-id 0xFFFFFFFF 0xFFFFFFFF 2 0xFFFF
quit
```

Read loop from the shell (one session set-up per command):

```bash
for i in $(seq 1 50); do
    chip-tool onoff read on-off $nodeId 1 --storage-directory /var/lib/chip-tool \
        | grep -q "OnOff: " || echo "read $i failed"
done
```

Check that the device is on the Thread network of the border router:

```bash
ot-ctl-iwxxx router table
ot-ctl-iwxxx child table
ot-ctl-iwxxx leaderdata
ot-ctl-iwxxx ping ff03::1
```

The device is listed in the router table or in the child table, and answers
the `ping ff03::1`.

- After a reboot of the i.MX93, `otbr-agent` resumes the same Thread
  network (see "Thread Network Configuration") and the device rejoins it
  without a power cycle. With
  `--storage-directory /var/lib/chip-tool`, `chip-tool` keeps its fabric and
  controls the device without a new commissioning.
- The SRP server of `otbr-agent` starts empty after every restart (new
  port, for example `Selected port 53539` in the log). The device
  registers again a few seconds after the border router publishes the SRP
  service in the Thread network data (`SrpServer: Received DNS update` in
  the log). Until then `chip-tool` cannot find the device (DNS-SD lookup
  timeout). Before sending a command, check that the device is listed:

  ```bash
  ot-ctl-iwxxx srp server host
  ot-ctl-iwxxx srp server service
  ```

- `Couldn't get ExampleOpCredsCAKey from storage` followed by
  `Generating RCAC` means that `chip-tool` started with an empty storage and
  created a new fabric. The device stays in the previous fabric: factory
  reset the device and commission it again with the persistent storage.
- `mDNS broadcast failed on mlan0: Cannot assign requested address` right
  after boot: the backbone interface has no IP address yet. Check
  `journalctl -u mcxw72-backbone`.
