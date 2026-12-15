# MCXW72 BLE + OpenThread RCP RFP: Firmware Update

The MCXW72 application and NBU firmware are updated from the i.MX93
through the MCXW72 ROM bootloader (ISP mode), entered by a software
request of `mcxw_isp` on the uart_mux control channel or, as fallback,
with the BOOT_CONFIG and RESET_b GPIOs. Two methods are described:

- manual update: copy the binaries to the i.MX93, then run `mcxw_isp`
  and `rblhost`;
- automatic update over Matter OTA, which also updates the host
  sources.

Build, wiring and `muxd` are described in [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md).

**Important**: `muxd` and the MCXW72 application must always have the same
release version. The Matter OTA update checks it, the manual update does
not: after a manual update, always run the check described in "Check the
Versions after a Manual Update".

## Table of Contents

- [MCXW72 BLE + OpenThread RCP RFP: Firmware Update](#mcxw72-ble--openthread-rcp-rfp-firmware-update)
  - [Table of Contents](#table-of-contents)
  - [MCXW72 Firmware Update from the i.MX93 (ROM ISP)](#mcxw72-firmware-update-from-the-imx93-rom-isp)
    - [Flashing the NBU and application binaries from the i.MX93](#flashing-the-nbu-and-application-binaries-from-the-imx93)
    - [Check the Versions after a Manual Update](#check-the-versions-after-a-manual-update)
  - [MCXW72 and Host Update over Matter OTA](#mcxw72-and-host-update-over-matter-ota)
    - [Build the OTA image](#build-the-ota-image)
    - [Run the update: commands on each machine](#run-the-update-commands-on-each-machine)
    - [Transfer time](#transfer-time)
    - [Anti-downgrade check](#anti-downgrade-check)
      - [Release numbering rule](#release-numbering-rule)
    - [Limits of the Matter OTA](#limits-of-the-matter-ota)

## MCXW72 Firmware Update from the i.MX93 (ROM ISP)

The MCXW72 application and NBU firmware are updated from the i.MX93 through
the MCXW72 ROM bootloader, with `mcxw_isp` and `rblhost`.

Two ISP entry methods are supported:

- **Software entry**: `mcxw_isp` sends an "enter ISP" request
  (`'I' 'S' 'P' 0x01`) on the uart_mux OTA channel `0x05` at the mux baud
  rate. The application answers `'I' 'S' 'P' 0x81` and calls the ROM API
  `runBootloader()` with argument `0xEB100000` (ISP, UART, instance 0): the
  MCXW72 resets into the ROM ISP. No GPIO is needed. This requires a
  running RFP application (`zephyr.elf` of this package).
- **BOOT_CONFIG pin**: BOOT_CONFIG high and a RESET_b pulse. This works
  whatever the MCXW72 firmware state (empty, hung or corrupted).

Without `--method`, `mcxw_isp` uses the pin method when `--boot-gpio` and
`--reset-gpio` are given, and the software entry otherwise. `--method auto`
tries the software entry first, then the pin method if the ROM does not answer
(GPIOs required).

```bash
systemctl stop mcxw72.target
mcxw_isp --uart /dev/ttyLP4 --method sw
rblhost -p /dev/ttyLP4,115200 -- get-property 1
rblhost -p /dev/ttyLP4,115200 -- reset
```

- BOOT_CONFIG pin method: `mcxw_isp --uart /dev/ttyLP4 --boot-gpio gpiochip0:5
  --reset-gpio gpiochip0:6`.
- Software entry with pin fallback: `mcxw_isp --uart /dev/ttyLP4 --method auto
  --boot-gpio gpiochip0:5 --reset-gpio gpiochip0:6`.
- `--method pin`, `--method auto` and `--exit` need `--boot-gpio` and
  `--reset-gpio`, otherwise `mcxw_isp` stops with an error (exit code 2).
- In both methods `mcxw_isp` then waits for the ROM ping response at 115200
  baud without flow control. The pin method sets BOOT_CONFIG back low.
- `rblhost -- reset` leaves ISP: BOOT_CONFIG is low, so the application boots.
- `mcxw_isp ... --exit` is the hardware fallback when the ROM does not
  answer: RESET_b pulse with BOOT_CONFIG low.
- Restart the services after the update: `systemctl start mcxw72.target`.
- `get-property 1` returns `Current Version = K3.1.0`.

| `mcxw_isp` option | Description |
|---|---|
| `--uart <dev>` | Mux UART to the MCXW72 (`/dev/ttyLP4`) |
| `--method auto\|sw\|pin` | ISP entry method. Default: `pin` if the GPIOs are given, else `sw`. `auto`: `sw`, then `pin` |
| `--boot-gpio <chip:line>` | i.MX93 GPIO to MCXW72 PTA4 BOOT_CONFIG (required for `pin` and `--exit`) |
| `--reset-gpio <chip:line>` | i.MX93 GPIO to MCXW72 RESET_b, open drain (required for `pin` and `--exit`) |
| `--exit` | Hardware reset with BOOT_CONFIG low: boot the application |
| `--mux-baud N` | Application mux baud rate for the software request (default 921600) |
| `--no-flow` | Software request without RTS/CTS (2-wire overlay) |
| `--isp-baud N` | ROM ISP baud rate (default 115200, max 230400) |
| `--timeout-ms N` | ROM ping timeout (default 3000) |
| `--sw-delay-ms N` | Delay between the software ISP request and the ROM ping (default 1500) |
| `--version` | Print the release version and exit |
| `-v` | Dump the bytes received during the ROM ping |

### Flashing the NBU and application binaries from the i.MX93

On a non-secured MCXW72, `rblhost write-memory` programs the raw binaries of
this package. `write-memory` needs raw binaries: use `zephyr.bin`, not
`zephyr.elf`.

Copy the binaries to the i.MX93, for example to `/tmp`:

```bash
imx93_ip=192.168.1.207
scp zephyr.bin mcxw72_nbu_dyn_full.bin root@$imx93_ip:/tmp/
```

Enter ISP and check the ROM:

```bash
systemctl stop mcxw72.target
mcxw_isp --uart /dev/ttyLP4 --method sw
rblhost -p /dev/ttyLP4,115200 -- get-property 1
```

If the application does not answer (empty, hung or corrupted), use the pin
method: `mcxw_isp --uart /dev/ttyLP4 --boot-gpio gpiochip0:5 --reset-gpio
gpiochip0:6`.

Program the NBU, then the application, then boot:

```bash
rblhost -p /dev/ttyLP4,115200 -- flash-erase-all 2
rblhost -p /dev/ttyLP4,115200 -- write-memory 0x48800000 /tmp/mcxw72_nbu_dyn_full.bin
rblhost -p /dev/ttyLP4,115200 -- flash-erase-all 0
rblhost -p /dev/ttyLP4,115200 -- write-memory 0x0 /tmp/zephyr.bin
rblhost -p /dev/ttyLP4,115200 -- reset
```

Then restart the services with `systemctl start mcxw72.target` and check
`hciconfig hci0`. The new application must have the same version as `muxd`,
otherwise `mcxw72-muxd` does not start: run the checks of "Check the
Versions after a Manual Update" below.

- Always erase before `write-memory`: the ROM does not program flash that is
  not erased. Without the erase, `rblhost` reports
  `Error: communication was aborted`.
- Memory ID `0` is the application flash, memory ID `2` the NBU flash.
  Erasing `2` removes the radio firmware: BLE and 802.15.4 stay down until the
  NBU image is written again.
- `rblhost -p /dev/ttyLP4,115200 -- get-property 17` reports the security
  state, which must be unsecured.
- Recovery: an erased application does not block the board. Enter ISP with
  the pin method and write `zephyr.bin` again.
- On an NBU mismatch, a strict firmware blocks only the BLE and Thread
  channels. The CONTROL and OTA channels stay open, so software ISP entry
  still works and the NBU can be written again.

### Check the Versions after a Manual Update

This check is mandatory after every manual update. `rblhost` writes any
binary without checking its version: a `zephyr.bin` from another release
is flashed and boots, but `muxd` refuses to start and BLE and Thread stay
down.

Before flashing, check that the host and the binary have the same version:

```bash
muxd --version
mcxw_isp --version
```

Both must print the version of the `zephyr.bin` to be flashed. The version
string is stored in clear in `zephyr.bin`:

```bash
grep -a -q -F "$(muxd --version)" /tmp/zephyr.bin && echo "version OK" || echo "VERSION MISMATCH"
grep -a -o -E '[0-9]+\.[0-9]+\.[0-9]+-ear[0-9]+[-a-z0-9]*' /tmp/zephyr.bin | sort -u
```

The first command checks that `zephyr.bin` contains the `muxd` version, the
second prints the version found in `zephyr.bin`. If the host version
differs, update `muxd` and `mcxw_isp` first (see "Build the C
Implementation" in [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md)).

After `rblhost -- reset` and `systemctl start mcxw72.target`, check that
`muxd` accepted the MCXW72 version:

```bash
systemctl status mcxw72-muxd
journalctl -u mcxw72-muxd | grep -iE 'version|NBU'
```

The log must contain `[muxd] MCXW72 version 4.5.0-rc2-rfp2 matches`. If
`mcxw72-muxd` failed with exit code 3, the versions differ or the MCXW72
does not answer: flash the `zephyr.bin` matching `muxd --version`. The
MCXW72 debug console prints the application version in its boot banner. See
"Host/Firmware Version Check" in
[mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md).

The log also contains `[muxd] MCXW72 NBU <version> matches`. If
`mcxw72-muxd` failed with exit code 4 (`--strict-nbu`), the NBU firmware is
not the one expected by the application: flash the
`mcxw72_nbu_dyn_full.bin` of the release. See "NBU Firmware Version Check"
in [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md).

## MCXW72 and Host Update over Matter OTA

The MCXW72 application, the NBU and optionally the host binaries (`muxd`,
`mcxw_isp`) can be delivered as one Matter OTA image. The i.MX93 runs the
OTA requestor; a second i.MX93 (or any Linux host) runs the OTA provider.

```text
build PC                    OTA provider              i.MX93 (requestor)
mcxw_ota_pack.sh  --.ota-->  chip-ota-provider-app  --Matter-->  mcxw_ota.sh
                                                                  |  mcxw_isp + rblhost
                                                                  v
                                                               MCXW72 (ROM ISP)
```

### Build the OTA image

```bash
R=sources/meta-nxp-connectivity/meta-nxp-connectivity-examples/recipes-imx/mcxw72-ble-ot-mux/files
$R/ota/mcxw_ota_pack.sh -a $R/mcxw72_binaries/zephyr.bin \
    -n $R/mcxw72_binaries/mcxw72_nbu_dyn_full.bin -H $R -o mcxw72_fw.ota
```

| Option | Description |
|---|---|
| `-a FILE` | MCXW72 application binary (`zephyr.bin`), required |
| `-n FILE` | NBU binary, required |
| `-H DIR` | Host sources (`Makefile`, `VERSION`, `src/`) added as `host.tar`; the version string is read from `VERSION` |
| `-s STR` | Version string; required without `-H`, must match `VERSION` with `-H` |
| `-V N` | Matter software version number (default 3) |
| `-v VID` / `-p PID` | Matter vendor and product ID (default `0xFFF1` / `0x8001`) |
| `-c gzip\|xz\|none` | Payload compression (default `gzip`). `xz` needs `xz` on the requestor. `mcxw_ota.sh` detects the format |
| `-o FILE` | Output `.ota` file (default `mcxw72_fw.ota`) |

The version string must be present in `zephyr.bin`, otherwise the image is
not built: host and firmware are strictly coupled.

### Run the update: commands on each machine

Three machines are used:

| Machine | Role | Runs |
|---|---|---|
| Build PC | Builds the OTA image | `mcxw_ota_pack.sh` |
| i.MX93 A (provider) | Serves the OTA image, commissions both nodes with `chip-tool` | `mcxw_ota_provider.sh` (`chip-ota-provider-app`, `chip-tool`) |
| i.MX93 B (requestor) | Board with the MCXW72 to update | `mcxw_ota.sh` (`chip-ota-requestor-app`, `mcxw_isp`, `rblhost`) |

Both i.MX93 must be on the same IP network (Ethernet or Wi-Fi backbone):
the provider commissions the requestor on the network, not over BLE.

Default values used by the scripts:

| Parameter | Provider (A) | Requestor (B) |
|---|---|---|
| Node ID | `0xDEADBEEF` | `0x1234567890` |
| Discriminator | `22` | `18` (`-d` on both scripts) |
| Passcode | `20202021` | `20202021` (`-p` on the provider script) |
| Secured port | `5565` | `5560` |
| Log / work directory | `/tmp/chip-ota-provider.log` | `/root/mcxw_ota/` |

**1. Build PC**: build the image and copy the files.

```bash
R=sources/meta-nxp-connectivity/meta-nxp-connectivity-examples/recipes-imx/mcxw72-ble-ot-mux/files
$R/ota/mcxw_ota_pack.sh -a $R/mcxw72_binaries/zephyr.bin \
    -n $R/mcxw72_binaries/mcxw72_nbu_dyn_full.bin -H $R -o mcxw72_fw.ota
provider_ip=192.168.1.208
requestor_ip=192.168.1.207
scp mcxw72_fw.ota $R/ota/mcxw_ota_provider.sh root@$provider_ip:/root/
scp $R/ota/mcxw_ota.sh root@$requestor_ip:/root/
```

**2. i.MX93 B (requestor)**: start first. It waits in commissioning mode,
then downloads, checks and flashes.

```bash
which chip-ota-requestor-app mcxw_isp rblhost make cc
systemctl is-active mcxw72.target
sh /root/mcxw_ota.sh
```

Leave it running. It prints `Executing: chip-ota-requestor-app ...` and
waits for the provider. Use `-g` to enter ISP with the BOOT_CONFIG/RESET_b
pins instead of the software request.

**3. i.MX93 A (provider)**: start the provider, commission both nodes and
announce the provider to the requestor.

```bash
which chip-ota-provider-app chip-tool
sh /root/mcxw_ota_provider.sh -f /root/mcxw72_fw.ota
tail -f /tmp/chip-ota-provider.log
```

The script runs four steps: start `chip-ota-provider-app` (with `-P 10`, see
"Transfer time"), commission the
provider and the requestor (`chip-tool pairing onnetwork-long`), write the
provider ACL, then `announce-otaprovider`. The requestor then queries the
provider and downloads the image.

**4. i.MX93 B (requestor)**: follow the update in the `mcxw_ota.sh` output.
`OTA image downloaded to /root/mcxw_ota/payload.tar` is printed, then the
MANIFEST check, the host build, the MCXW72 flashing and the final checks.
After the update:

```bash
muxd --version
journalctl -u mcxw72-muxd -b | grep MCXW72
hciconfig hci0
ot-ctl-iwxxx state
```

`muxd --version` and the `[muxd] MCXW72 version ... matches` line show the
new version, the `[muxd] MCXW72 NBU ... matches` line shows the expected
NBU, `hci0` is UP RUNNING, the Thread state is `leader`, `router` or
`child`.

To apply a payload tar already on the requestor without a Matter download
(for example after a failed transfer): `sh /root/mcxw_ota.sh -f
/root/mcxw_ota/payload.tar`. The provider is not needed in this case.

On failure after the flashing has started, `mcxw_ota.sh` restores the host
binaries from `*_backup` and reflashes the MCXW72 from the last good image
(`/root/mcxw_ota/last_ok`). The configuration files in `/etc`
(`/etc/default/mcxw72`, `/etc/mcxw72/thread.conf`) are not modified by the
update. Other `mcxw_ota.sh` options: `-d N` (Matter discriminator of the
requestor, default 18), `-u DEV` (ISP UART, default `/dev/ttyLP4`).

### Transfer time

BDX sends the image in blocks of 1024 bytes, one Matter round trip per
block: the transfer time is the number of blocks multiplied by the round
trip time. Three settings reduce it:

- Wi-Fi power save off on both i.MX93: with power save, the access point
  holds the frames until the next beacon. `mcxw72-backbone` sets
  `iw dev mlan0 set power_save off` after the Wi-Fi association
  (`WIFI_POWER_SAVE=off` in `/etc/default/mcxw72`). Check it with
  `iw dev mlan0 get power_save`.
- Provider poll interval: `mcxw_ota_provider.sh` starts
  `chip-ota-provider-app` with `-P 10` (10 ms BDX poll interval).
- Compressed payload: `mcxw_ota_pack.sh` compresses the payload with gzip by
  default (640 KB to 400 KB, 352 KB with `-c xz`).

An Ethernet backbone on both i.MX93 is faster than Wi-Fi.

### Anti-downgrade check

The Matter `SoftwareVersion` only protects `chip-ota-requestor-app`, not the MCXW72 or the host
binaries. `mcxw_ota.sh` therefore checks the versions itself, after the MD5 check and before
anything is stopped or flashed:

| Component | Image version | Installed version | Rule |
|-----------|---------------|-------------------|------|
| `zephyr.bin` + `muxd`/`mcxw_isp` (coupled) | `number=` in MANIFEST | `number=` in `/root/mcxw_ota/last_ok/MANIFEST` | image >= installed |
| NBU | `nbu_version=` in MANIFEST (`-N` of `mcxw_ota_pack.sh`) | last `NBU firmware X.Y.Z` line of `journalctl -u mcxw72-muxd` | image >= installed |

- Each field is compared as an integer (`4.5.0.9 < 4.5.0.10`, `1.9.38 < 1.10.0`).
- The same number is accepted only with the same version string (reflash of the same release).
  The same number with another string is refused: `VERSION_TWEAK` was not incremented.
- An image without `number=` is refused.
- On the first update there is no `last_ok` yet, so the application/host number is not checked.
- Without `nbu_version` in MANIFEST, the NBU is not checked.
- The NBU version is the 3-byte `versionNumber` of the NBU info block (read with
  `PLATFORM_GetNbuInfo()`), not a string in the binary. The NBU of this release reports
  `1.9.41` with sha `d8d0a414cd25fe28`. At boot the application also compares the running NBU
  with `CONFIG_APP_NBU_EXPECTED_VERSION` (see "NBU Firmware Version Check" in
  [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md)).
- `-F` skips the check, for a deliberate downgrade:
  `mcxw_ota.sh -F -f /root/mcxw_ota/payload.tar`.

#### Release numbering rule

The version string (`4.5.0-rc2-rfp2`) is a label for humans and is never compared: a text
comparison cannot order `rfp-rc2` and `rfp` correctly. The order comes only from the release
number `MAJOR.MINOR.PATCHLEVEL.VERSION_TWEAK`, read from the `VERSION` file
(`make -s number`):

- MAJOR.MINOR.PATCHLEVEL follow the NXP Zephyr downstream release the patch applies on
  (`nxp-v4.5.0-rc2` gives `4.5.0`).
- `EXTRAVERSION` is `rc<N>-rfp<D>` on a release candidate, `rfp<D>` on the final release, with
  `<D>` the RFP drop number (1..9) on the same Zephyr release.
- `VERSION_TWEAK` is `N x 10 + D` on a release candidate and `200 + D` on the final release, so
  the number always grows.
- Both `VERSION` files (Zephyr sample and `mcxw72-ble-ot-mux` recipe) must stay identical.
- `VERSION_TWEAK` is only used by the OTA check. The firmware banner, the VER answer and the
  strict muxd/firmware check use `APP_VERSION_STRING` (`MAJOR.MINOR.PATCHLEVEL-EXTRAVERSION`),
  which Zephyr builds without the TWEAK. Change `EXTRAVERSION` for every delivery as well, so
  that a manual flash of one side only is still detected by muxd.

| Zephyr release | Drop | EXTRAVERSION | VERSION_TWEAK | number | string |
|----------------|------|--------------|---------------|--------|--------|
| `nxp-v4.5.0-rc2` | 1 | `rc2-rfp1` | 21 | `4.5.0.21` | `4.5.0-rc2-rfp1` |
| `nxp-v4.5.0-rc2` | 2 | `rc2-rfp2` | 22 | `4.5.0.22` | `4.5.0-rc2-rfp2` |
| `nxp-v4.5.0-rc3` | 1 | `rc3-rfp1` | 31 | `4.5.0.31` | `4.5.0-rc3-rfp1` |
| `nxp-v4.5.0` | 1 | `rfp1` | 201 | `4.5.0.201` | `4.5.0-rfp1` |

A PRC board (`3.0.0-rfp-rc1`, number `3.0.0.1`) accepts the RFP image: `4.5.0.21` is
higher.

On refusal the log shows `Downgrade refused: ...` then `Version check failed, nothing changed`.

### Limits of the Matter OTA

- Unsigned raw binaries with `write-memory` only work on a non-secured MCXW72. Production must use `.sb3`
  files with `receive-sb-file` (open point O1).
- The script does not report the update result to Matter: the requestor app is stopped after the download,
  so `ApplyUpdateRequest` and `NotifyUpdateApplied` are not sent.
- A power loss during the write leaves the MCXW72 in ISP or without a valid application. Recover it with
  `mcxw_ota.sh -g -f /root/mcxw_ota/payload.tar`. The payload is stored under `/root`, so it survives a
  reboot.
