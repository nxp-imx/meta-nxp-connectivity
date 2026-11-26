# MCXW72 BLE + OpenThread RCP PRC

This package is documented in three files:

- [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md): build, programming, wiring, `muxd` and manual
  start of `btattach` and `otbr-agent`, manual Thread network creation.
- [mcxw72-ble-ot-rcp-MATTER.md](mcxw72-ble-ot-rcp-MATTER.md): systemd services, backbone interface,
  persistent Thread network, Matter commissioning and control.
- [mcxw72-ble-ot-rcp-OTA.md](mcxw72-ble-ot-rcp-OTA.md): MCXW72 firmware update from the i.MX93
  (manual ROM ISP update and automatic update over Matter OTA).

## Table of Contents

- [Overview](#overview)
- [What's New in PRC](#whats-new-in-prc)
- [PRC Package Contents](#prc-package-contents)
- [MCXW72 Firmware Programming](#mcxw72-firmware-programming)
  - [Application firmware](#application-firmware)
  - [NBU firmware](#nbu-firmware)
- [Physical Wiring (MCXW72 LPUART1 with RTS/CTS, ROM ISP control)](#physical-wiring-mcxw72-lpuart1-with-rtscts-rom-isp-control)
- [MCXW72 Debug Console](#mcxw72-debug-console)
- [Linux Host: C Implementation](#linux-host-c-implementation)
  - [Source Code Organization: Shared and Linux-Only](#source-code-organization-shared-and-linux-only)
  - [Build the C Implementation](#build-the-c-implementation)
  - [Run the C Implementation](#run-the-c-implementation)
- [Manual Host Start-up](#manual-host-start-up)
  - [Start btattach and otbr-agent](#start-btattach-and-otbr-agent)
  - [Create a Thread Network](#create-a-thread-network)
- [Host/Firmware Version Check](#hostfirmware-version-check)
- [On-Wire Frame Format](#on-wire-frame-format)
  - [Frame Layout](#frame-layout)
  - [FCS Coverage](#fcs-coverage)
  - [Channel Identifiers](#channel-identifiers)
  - [Field Details](#field-details)
  - [FCS Configuration](#fcs-configuration)
  - [Buffer Sizes](#buffer-sizes)
- [PRC QA Validation Status](#prc-qa-validation-status)
  - [Host/Firmware Version Check](#hostfirmware-version-check-1)
  - [systemd Services and Thread Network](#systemd-services-and-thread-network)
  - [Matter Commissioning](#matter-commissioning)
  - [Matter Controller Operation](#matter-controller-operation)
  - [BLE and Thread Coexistence Stress](#ble-and-thread-coexistence-stress)
  - [MCXW72 Firmware Update (ROM ISP)](#mcxw72-firmware-update-rom-isp)
  - [Matter OTA](#matter-ota)
  - [Observation](#observation)
- [Related Documents](#related-documents)

## Overview

This PRC package enables the MCXW72 to operate as an RCP connected to a Linux host over a single physical UART with HW flow control.

The UART transports both:

- **BLE HCI (H4)**, consumed by BlueZ (`btattach`)
- **OpenThread Spinel (HDLC)**, consumed by the OpenThread host in RCP mode

The provided `muxd` userspace daemon multiplexes and demultiplexes these logical interfaces over the physical UART. It opens the physical UART and creates two pseudo-terminals (PTYs). No kernel multiplexer module is required.

## What's New in PRC

Compared with EAR2:

- **New wiring (breaking change)**: LPUART1 RX/TX move from PTB3/PTB2 to
  PTC2/PTC3 (ROM ISP pins). RTS/CTS stay on PTB5/PTB4. Two extra wires
  connect i.MX93 GPIOs to MCXW72 BOOT_CONFIG (PTA4) and RESET_b (PTD0). JP6
  must be shorted on the FRDM-MCXW72. The EAR2 `zephyr.elf` does not work
  with the PRC wiring: use the PRC `zephyr.elf`, `muxd`, `mcxw_isp` and
  device tree together.
- **Strict host/firmware version check**: `muxd` and the MCXW72 application
  carry the same release version (`3.0.0-prc-rc1`). At start-up `muxd`
  queries the MCXW72 version on the uart_mux control channel `0x03` and
  refuses to start (exit code 3) if the versions differ or if the MCXW72
  does not answer. The MCXW72 also logs the mismatch on its debug console.
  See "Host/Firmware Version Check".
- **NBU firmware version report**: the MCXW72 application reads the NBU
  firmware version at boot and logs it on its debug console. `muxd` asks for
  it on the control channel and prints it at start-up. This check is
  informative only and never blocks `muxd`.
- **systemd services**: `muxd`, `btattach`, `otbr-agent` and the Thread
  network bring-up run as systemd services grouped in `mcxw72.target`,
  started at boot. See "systemd Services" in `mcxw72-ble-ot-rcp-MATTER.md`.
- **Backbone service**: `mcxw72-backbone.service` selects the `otbr-agent`
  backbone before `otbr-agent` starts: Ethernet if a cable is plugged,
  otherwise Wi-Fi (IW612 driver, `wpa_supplicant`, DHCP on `mlan0`).
  See "Backbone Interface" in `mcxw72-ble-ot-rcp-MATTER.md`.
- **Persistent Thread network**: the Thread network parameters are stored in
  `/etc/mcxw72/thread.conf`. At every start the node joins the same Thread
  network. The full active dataset is saved in
  `/etc/mcxw72/thread-dataset.hex`. See "Thread Network Configuration" in `mcxw72-ble-ot-rcp-MATTER.md`.
- **New `muxd` options**: `--link-dir DIR` publishes the PTYs at fixed paths
  (`DIR/ble`, `DIR/thread`), `--version` prints the release version. The
  services run `muxd` with `--sched 3` (COEX-SAFE scheduler).
- **MCXW72 and host update over Matter OTA**: one Matter OTA image carries
  the MCXW72 application, the NBU firmware and the `muxd`/`mcxw_isp`
  sources. The requestor i.MX93 checks, builds, installs and flashes them,
  checks BLE and Thread, and rolls back on failure. See "MCXW72 and Host
  Update over Matter OTA" in `mcxw72-ble-ot-rcp-OTA.md`.
- **NBU firmware**: updated `mcxw72_nbu_dyn_full.bin` with a BLE Link Layer
  fix. The NBU version number is the same as in EAR2: identify the PRC
  image by its MD5 checksum `c0174dc5236a2e86a9522b9e81b4cd52` (EAR2:
  `75e91d7dfae1eeeb6877150faf4b4c8d`). Program it on every board.
- **MCXW72 firmware update from the i.MX93**: the application and NBU
  firmware are updated through the MCXW72 ROM bootloader (ISP mode) with the
  new `mcxw_isp` host tool and `rblhost`. See "MCXW72 Firmware Update from
  the i.MX93" in `mcxw72-ble-ot-rcp-OTA.md`.
- **New `rblhost` Yocto recipe** (`rblhost/rblhost_0.3.0.bb` and
  `rblhost-crates.inc`): builds `rblhost` v0.3.0, the NXP MCU ROM bootloader
  host utility (Rust, blhost equivalent), from
  https://github.com/nxp-mcuxpresso/rblhost and installs it as
  `/usr/bin/rblhost`. It talks to the MCXW72 ROM ISP over `/dev/ttyLP4` at
  115200 baud to erase and program the application and NBU flash. Add
  `rblhost` to the i.MX93 image together with `mcxw72-ble-ot-mux`.
- **Two ISP entry methods**:
  - software request to the running application on the uart_mux OTA channel
    `0x05`, no GPIO needed. The application calls the ROM API
    `runBootloader()`.
  - BOOT_CONFIG + RESET_b driven by two i.MX93 GPIOs, works whatever the
    MCXW72 firmware state (empty, hung or corrupted).
- **i.MX93 device tree**: GPIO_IO05/IO06 are also muxed as GPIO for
  BOOT_CONFIG and RESET_b (`imx93-11x11-frdm-mcxw72-ble-ot-rcp.dts` and
  `.dtb` updated).
- **`mcxw72-ble-ot-mux` recipe**: also builds and installs `mcxw_isp`
  (`/usr/sbin/mcxw_isp`), the systemd units, `/etc/default/mcxw72`,
  `/etc/mcxw72/thread.conf`, `/etc/mcxw72/wpa_supplicant.conf`,
  `/usr/sbin/mcxw72_thread_up.sh` and `/usr/sbin/mcxw72_backbone_up.sh`. The shared
  sources (`src/shared/`) are unchanged.
- **MCXW72 application**: version `3.0.0-prc-rc1`, with the software ISP
  entry and the version answer enabled. BLE and OpenThread behavior is
  unchanged.

## PRC Package Contents

- `zephyr.elf`: MCXW72 application firmware for boards using the internal FRO32K (no external 32 kHz crystal). Program using J-Link.
- `zephyr.bin`: same application firmware as a raw binary, for `rblhost write-memory` from the i.MX93.
- `mcxw72_nbu_dyn_full.bin`: MCXW72 dynamic NBU firmware (MD5
  `c0174dc5236a2e86a9522b9e81b4cd52`).
- `mux daemon`: C implementation of the Linux host UART multiplexer daemon.
- `systemd/`: systemd units (`mcxw72.target`, `mcxw72-muxd.service`,
  `mcxw72-btattach.service`, `mcxw72-otbr.service`, `mcxw72-thread.service`,
  `mcxw72-backbone.service`), `mcxw72.default` (`/etc/default/mcxw72`),
  `thread.conf` (`/etc/mcxw72/thread.conf`), `wpa_supplicant.conf`
  (`/etc/mcxw72/wpa_supplicant.conf`), `mcxw72_thread_up.sh` and
  `mcxw72_backbone_up.sh`.
- `VERSION`: release version shared by `muxd`, `mcxw_isp` and the MCXW72
  application.
- `mcxw_isp`: Linux host tool that puts the MCXW72 into ROM ISP mode for firmware update with `rblhost`.

## MCXW72 Firmware Programming

### Application firmware

Program the application firmware `zephyr.elf` for boards relying on the internal FRO32K using J-Link.
```bash
loadfile zephyr.elf
r
g
exit
```

### NBU firmware

Program `mcxw72_nbu_dyn_full.bin` by following the official Zephyr FRDM-MCXW72 NBU flashing procedure:

[Zephyr FRDM-MCXW72 NBU flashing instructions](https://docs.zephyrproject.org/latest/boards/nxp/frdm_mcxw72/doc/index.html#nbu-flashing)

The MCXW72 application logs the NBU firmware version at boot on its debug
console (`NBU firmware version: <x.y.z> build: <n> tag: <tag> variant: <variant>
type: <type> sha: <sha>`). `muxd` prints the same string at start-up
(`[muxd] MCXW72 NBU ...`).

## Physical Wiring (MCXW72 LPUART1 with RTS/CTS, ROM ISP control)

The firmware runs uart_mux on LPUART1 at 921600 baud, 8N1, with hardware
RTS/CTS flow control. RX/TX are on PTC2/PTC3, the MCXW72 ROM ISP pins, so the
same UART carries the mux and the firmware update. Two i.MX93 GPIOs drive
BOOT_CONFIG and RESET_b.

| # | MCXW72 signal | Pin  | FRDM-MCXW72         | FRDM-IMX93 (P11) | i.MX93 signal          | Use                |
|---|---------------|------|---------------------|------------------|------------------------|--------------------|
| 1 | LPUART1_RX    | PTC2 | J4-1 (UART1_RX)     | 27 (GPIO_IO00)   | LPUART5_TX             | Mux + ROM ISP      |
| 2 | LPUART1_TX    | PTC3 | J4-2 (UART1_TX)     | 28 (GPIO_IO01)   | LPUART5_RX             | Mux + ROM ISP      |
| 3 | LPUART1_RTS_b | PTB5 | J5 SCL              | 3 (GPIO_IO02)    | LPUART5_CTS_B          | Mux flow control   |
| 4 | LPUART1_CTS_b | PTB4 | J5 SDA              | 5 (GPIO_IO03)    | LPUART5_RTS_B          | Mux flow control   |
| 5 | BOOT_CONFIG   | PTA4 | J4-3 (SWO/BOOT_CFG) | 29 (GPIO_IO05)   | GPIO2_IO05, push-pull  | High at reset: ISP |
| 6 | RESET_b       | PTD0 | J3-3 (RESET)        | 31 (GPIO_IO06)   | GPIO2_IO06, open drain | Reset pulse        |
| - | GND           |      | J6 GND              | 6                | GND                    |                    |6
- Short JP6 on the FRDM-MCXW72: the MCU-Link VCOM is disconnected from
  PTC2/PTC3 and the i.MX93 owns the link. Open JP6 (and disconnect wires 1-2)
  to use `blhost` from a PC over the MCU-Link VCOM.
- On MCXW727C, LPUART1 RTS/CTS only exist on PTB5/PTB4. `lpi2c1`
  (FXLS8974 accelerometer) is disabled in the firmware to free PTB4/PTB5.
- The i.MX93 device tree `imx93-11x11-frdm-mcxw72-ble-ot-rcp.dts` remaps
  LPUART5 to GPIO_IO00..IO03 with `uart-has-rtscts` and muxes GPIO_IO05/IO06
  as GPIO. The port is `/dev/ttyLP4`. GPIO2 is `gpiochip0`: BOOT_CONFIG is
  `gpiochip0:5`, RESET_b is `gpiochip0:6`.
  This device tree is not part of the `mcxw72-ble-ot-mux` recipe. It is
  provided by the kernel recipe in
  `meta-nxp-connectivity/meta-nxp-otbr/recipes-kernel/linux/files/dts/`.
- On a customer platform, the Linux UART device name depends on the hardware.

## MCXW72 Debug Console

The console, shell and logs are on LPUART0 at 115200 baud, 8N1, without flow
control. The J14 MCU-Link VCOM no longer carries the console: connect an
external 3.3 V USB-UART adapter (for example FTDI TTL-232R-3V3).

| MCXW72 signal | Pin   | FRDM-MCXW72 | USB-UART adapter |
|---------------|-------|-------------|------------------|
| LPUART0_TX    | PTA17 | J5 TX       | RX               |
| LPUART0_RX    | PTA16 | J5 RX       | TX               |
| GND           |       | J5 GND      | GND              |

- Cross TX and RX. Do not connect the adapter VCC pin: the board is powered
  from USB.
- Use 3.3 V logic levels only, a 5 V adapter can damage the MCXW72.

## Linux Host: C Implementation

This package ships a C implementation of the daemon. It implements the on-wire frame format and communicates with the `uart_mux` firmware on the MCXW72. RTS/CTS (CRTSCTS) is enabled by default and is required with this firmware, so do not pass `--no-flow`. Other options include `--crc-init0` and `--replay`. A native or cross-compilation C toolchain is required.

The daemon creates two PTYs and prints the BLE and OpenThread attachment information.

```text
                         +----------------------- muxd -----------------------+
Physical UART <--------> | UART                                         |    |
(to MCXW72)              |   | demultiplex by channel ID                |    |
                         |   +--> /dev/pts/X (HCI)    <-- BlueZ         |    |
                         |   +--> /dev/pts/Y (Spinel) <-- OpenThread    |    |
                         +----------------------------------------------------+
```

### Source Code Organization: Shared and Linux-Only

The protocol logic is written once and compiled on both sides of the UART. The
MCXW72 firmware (Zephyr) and the i.MX93 daemon (`muxd`, Linux) build the
**same C files** for framing, FCS, demultiplexing, H4 packet assembly and
Spinel/HDLC handling. Each side only adds a small OS port that supplies the
real I/O (UART driver, threads, PTYs) through callbacks.

```text
          MCXW72 (Zephyr)                          i.MX93 (Linux)
  +-------------------------------+      +-------------------------------+
  | zephyr.elf (prebuilt)         |      | muxd.c (CLI, poll() loop)     |
  |                               |      |                               |
  +-------------------------------+      +-------------------------------+
  | Zephyr OS port                |      | port_linux.c  (OS port)       |
  +===============================+      +===============================+
  | SHARED: uart_mux.c            |      | SHARED: uart_mux.c            |
  |         hci_bridge.c          | UART |         hci_bridge.c          |
  |         spinel_bridge.c       |<====>|         spinel_bridge.c       |
  +===============================+      +===============================+
```

#### Shared sources (identical on Zephyr and Linux)

These files must stay byte-for-byte identical. They contain no Zephyr or
Linux API calls: every OS service is reached through the function pointers
declared in `bridge_port.h` and the uart_mux I/O structure.

| File (in `src/shared/`) | Role |
|---|---|
| `uart_mux.c` | Frame encoder/decoder: SYNC, CHANNEL, FLAGS, LENGTH, FCS16, resynchronization |
| `uart_mux_int.h` | Internal uart_mux definitions (frame constants, channel IDs, I/O callbacks) |
| `hci_bridge.c` / `hci_bridge.h` | BLE channel: H4 packet assembly and HCI forwarding, NBU event fix-ups |
| `spinel_bridge.c` / `spinel_bridge.h` | Thread channel: HDLC Spinel frame delimiting (with `0x7D` escape tracking) |
| `bridge_port.h` | OS port interface: callbacks each OS must implement |

On the MCXW72 side, these shared sources are already compiled into the
supplied `zephyr.elf`. On the Linux side, the same sources are shipped in
`src/shared/` and compiled into `muxd`. Do not modify the files in
`src/shared/`: `muxd` must stay byte-for-byte compatible with the protocol
built into `zephyr.elf`, and a change on the Linux side only can break the
communication with the MCXW72.

#### Linux-only sources (i.MX93 host)

| File | Role |
|---|---|
| `src/muxd.c` | Daemon entry point: command line (`--uart`, `--baud`, `--no-flow`, `--sched`, `--link-dir`, `--replay`, `--version`, `-v`), version check, `poll()` main loop |
| `src/version_check.c` / `src/version_check.h` | Version request to the MCXW72 on the control channel `0x03` before the mux starts |
| `src/port_linux.c` / `src/port_linux.h` | Linux OS port: opens and configures the UART (`termios`, CRTSCTS), creates the HCI and Spinel PTYs, implements the `bridge_port.h` callbacks |
| `src/mcxw_isp.c` | ROM ISP entry tool: software request on the OTA channel, or BOOT_CONFIG and RESET_b, then waits for the ROM ping response |
| `Makefile` | Builds `muxd` and `mcxw_isp`. Reads `VERSION`; `make version` prints the release version |
| `VERSION` | Release version compiled into `muxd` and `mcxw_isp` |
| `systemd/*` | systemd units, `/etc/default/mcxw72`, `thread.conf`, `wpa_supplicant.conf`, `mcxw72_thread_up.sh` and `mcxw72_backbone_up.sh` |

### Build the C Implementation

The C daemon is split into a thin wire-up (`src/muxd.c`), a Linux OS port
(`src/port_linux.c`), and the shared wire-protocol logic (`src/shared/`). Use
the supplied Makefile to build all of them:

```bash
make
```

### Run the C Implementation

On the i.MX93 image, the systemd services start `muxd`, `btattach` and
`otbr-agent` at boot (see "systemd Services" in `mcxw72-ble-ot-rcp-MATTER.md`). Stop them before running
`muxd` by hand: `systemctl stop mcxw72.target`.

```bash
./muxd --uart /dev/ttyLP4 --baud 921600
```

For verbose logging:

```bash
./muxd --uart /dev/ttyLP4 --baud 921600 -v
```

The daemon creates two PTYs.

```text
BLE HCI PTY:   /dev/pts/X  -> btattach -B /dev/pts/X -P h4
OT Spinel PTY: /dev/pts/Y  -> spinel+hdlc+uart:///dev/pts/Y?uart-baudrate=921600
```

The PTY numbers are dynamically assigned. Use the paths printed by `muxd`, or
use `--link-dir` to get fixed paths.

| `muxd` option | Description |
|---|---|
| `--uart <dev>` | Physical UART to the MCXW72 (`/dev/ttyLP4`) |
| `--baud N` | Baud rate (default 921600) |
| `--no-flow` | Disable RTS/CTS (2-wire overlay only) |
| `--sched N` | Egress scheduler profile: `0` STRICT BLE>Thread (default), `1` WRR 3:1, `2` STRICT Thread>BLE, `3` COEX-SAFE WRR BLE:Thread 2:1 (recommended for BLE and Thread traffic at the same time) |
| `--link-dir DIR` | Create `DIR/ble` and `DIR/thread` links to the PTYs, then `DIR/ready`. They are removed when `muxd` stops |
| `--version` | Print the release version and exit |
| `-v` | Verbose logs |

## Manual Host Start-up

This section starts the host side by hand, without the systemd services of
`mcxw72-ble-ot-rcp-MATTER.md`. Stop the services first: `systemctl stop mcxw72.target`.

### Start btattach and otbr-agent

Start `muxd` with fixed PTY paths, then attach BlueZ to the BLE PTY and
start `otbr-agent` on the Thread PTY. `<backbone>` is the backbone interface
(`eth0` or `mlan0`). On the i.MX93 image the OpenThread binaries are
`otbr-agent-iwxxx` and `ot-ctl-iwxxx` (`OTBR_AGENT` and `OT_CTL` in
`/etc/default/mcxw72`).

```bash
mkdir -p /run/mcxw72
./muxd --uart /dev/ttyLP4 --baud 921600 --sched 3 --link-dir /run/mcxw72 &
btattach -B /run/mcxw72/ble -P h4 &
otbr-agent-iwxxx -I wpan0 -B <backbone> \
    'spinel+hdlc+uart:///run/mcxw72/thread?uart-baudrate=921600' \
    trel://<backbone> &
```

Check BLE:

```bash
hciconfig hci0
```

`hci0` must report `UP RUNNING`.

### Create a Thread Network

Create a new Thread network with a random dataset and start it:

```bash
ot-ctl-iwxxx dataset init new
ot-ctl-iwxxx dataset commit active
ot-ctl-iwxxx ifconfig up
ot-ctl-iwxxx thread start
```

Each command prints `Done`. After a few seconds the node becomes leader:

```bash
ot-ctl-iwxxx state
ot-ctl-iwxxx dataset active
```

To set fixed parameters, replace `dataset init new` with `dataset channel`,
`dataset panid`, `dataset extpanid`, `dataset networkname`,
`dataset networkkey` and the other `dataset` fields before
`dataset commit active`. The network created by hand is not restored at the
next boot: the persistent network is described in "Thread Network
Configuration" in `mcxw72-ble-ot-rcp-MATTER.md`.

## Host/Firmware Version Check

`muxd`, `mcxw_isp` and the MCXW72 application are built from the same
release version, `3.0.0-prc-rc1`. Before starting the mux, `muxd` sends a
version request on the control channel `0x03` and compares the answer:

```text
[muxd] MCXW72 version 3.0.0-prc-rc1 matches
```

If the versions differ, or if the MCXW72 does not answer (application from
an older release, or no application), `muxd` prints both versions and exits
with code 3. Update the MCXW72 application or the host binaries so that both
have the same version. There is no option to bypass the check.

- `muxd --version` and `mcxw_isp --version` print the host version.
- The MCXW72 application prints its version in the boot banner of the debug
  console, and logs a warning when the host version differs.
- With systemd, exit code 3 is not restarted: check
  `journalctl -u mcxw72-muxd`.

| Control message | Bytes |
|---|---|
| Request (host to MCXW72) | `'V' 'E' 'R' 0x01` + host version string |
| Answer (MCXW72 to host) | `'V' 'E' 'R' 0x81` + status (`0` no host version, `1` match, `2` mismatch) + MCXW72 version string |
| NBU request (host to MCXW72) | `'V' 'E' 'R' 0x02` |
| NBU answer (MCXW72 to host) | `'V' 'E' 'R' 0x82` + status (`0` NBU version read, `1` not available) + NBU version string |

After the version check, `muxd` asks for the NBU firmware version and prints
it:

```text
[muxd] MCXW72 NBU version: 1.2.3 build: 4 tag: <tag> variant: <variant> type: <type> sha: <sha>
```

If the MCXW72 does not answer this request (application from an older
release), `muxd` prints `[muxd] MCXW72 NBU unknown (no answer)` and starts
normally.

## On-Wire Frame Format

The UART multiplexing frame matches the Zephyr `uart_mux` module byte-for-byte.

### Frame Layout

| Order | Field | Size | Wire encoding | Description |
|---:|---|---:|---|---|
| 1 | **Start SYNC** | 1 byte | `0x7E` | Marks the beginning of the frame. |
| 2 | **CHANNEL** | 1 byte | Channel identifier | Selects the logical payload destination. |
| 3 | **FLAGS** | 1 byte | Bit field | Bit 0 carries the protocol version. Bits 1 to 7 are reserved. |
| 4 | **LENGTH** | 2 bytes | 16-bit little-endian | Number of bytes in `PAYLOAD`, from 0 to 2048. |
| 5 | **PAYLOAD** | 0 to 2048 bytes | Opaque data | Complete OpenThread Spinel/HDLC or BLE HCI H4 frame. |
| 6 | **FCS16** | 2 bytes | 16-bit little-endian | CRC calculated over `CHANNEL + FLAGS + LENGTH + PAYLOAD`. |
| 7 | **End SYNC** | 1 byte | `0x7E` | Marks the end of the frame and can also precede the next frame. |

### FCS Coverage

```text
Start SYNC | CHANNEL | FLAGS | LENGTH | PAYLOAD | FCS16 | End SYNC
             <-------- fields covered by FCS16 -------->
```

### Channel Identifiers

| Channel | Purpose | `muxd` behavior |
|---|---|---|
| `0x01` | OpenThread Spinel/HDLC | Routed to the Spinel PTY. |
| `0x02` | BLE HCI H4 | Routed to the HCI PTY. |
| `0x03` | Control, internal | Version check at start-up, other messages logged or ignored. |
| `0x04` | Diagnostic | Logged or ignored. |
| `0x05` | OTA | Logged or ignored by `muxd`. Used by `mcxw_isp` for the software ISP request. |

### Field Details

- **SYNC** is `0x7E` at both the start and the end of every frame.
- **FLAGS** is one byte. Bit 0 is the protocol version. Bits 1 to 7 are reserved and transmitted as zero.
- **LENGTH** is a 16-bit little-endian payload size with a maximum value of 2048 bytes.
- **FCS16** uses CRC-16/CCITT reflected with polynomial `0x8408`. It is transmitted little-endian and calculated over `CHANNEL + FLAGS + LENGTH + PAYLOAD`.
- **Delimiting** uses the explicit payload length. The trailing SYNC is validated and can also serve as the opening SYNC of the next frame.
- On an FCS or frame-format error, `muxd` resynchronizes. A SYNC is accepted as a frame start only when followed by a known channel identifier.
- A **Thread payload** is a complete native HDLC Spinel frame and is forwarded verbatim. The `0x7D` escape is tracked so that an escaped `0x7E` is not treated as an HDLC delimiter.
- A **BLE payload** is a complete HCI H4 frame, including the type octet and data. The C implementation assembles the BlueZ byte stream into complete H4 packets using the H4 type and length rules.

### FCS Configuration

For this PRC package, the default FCS configuration used by the supplied `muxd` implementation is:

| Parameter | Value |
|---|---|
| Algorithm | CRC-16/CCITT reflected |
| Polynomial | `0x8408`, reflected form of `0x1021` |
| Initial value | `0xFFFF` |
| Final XOR | None |
| FCS wire byte order | Little-endian |

The C implementation also provides `--crc-init0` for use with an MCXW72 firmware configuration that initializes the FCS to `0x0000`.

### Buffer Sizes

These limits are defined in the shared headers, so `muxd` and `zephyr.elf`
use the same values:

| Constant | Header | Value | Rationale |
|---|---|---:|---|
| `UART_MUX_PAYLOAD_MAX` | `uart_mux_int.h` | 2048 | Maximum frame `LENGTH`. |
| `SPINEL_BRIDGE_FRAME_MAX` | `spinel_bridge.h` | 2048 | Maximum Spinel/HDLC frame on the Thread channel. |
| `HCI_BRIDGE_FRAME_MAX` | `hci_bridge.h` | 512 | H4 assembler bound for BLE HCI and ISO traffic, including margin. |

## PRC QA Validation Status

The PRC release was evaluated using the following QA test scenarios.

### Host/Firmware Version Check

| Test | Result |
|---|---|
| Same version on host and MCXW72: `muxd` starts | Test Pass|
| Different version on the MCXW72: `muxd` exits with code 3 | Test Pass|

### systemd Services and Thread Network

| Test | Result |
|---|---|
| After boot, `mcxw72.target` active, `hci0` UP, Thread attached | Test Pass (Needed to provide permission to files)|
| After `systemctl restart mcxw72.target` or reboot, same Thread network | Test Pass|

### Matter Commissioning

| Test | Result |
|---|---|
| Commissioning success rate | Test Pass 100% on 250 iterations , Avg Commissioning Time - 12-15 secs|

### Matter Controller Operation

After successful commissioning:

| Test | Result |
|---|---|
| Device remains in the Matter fabric | Test Pass with 24 Hrs Test|
| Read and write operations | Test Pass|
| Fast and large attribute reads | Test Pass|

### BLE and Thread Coexistence Stress

BLE and Thread share the MCXW72 radio. The first scenario is the main one;
the BLE scans are references.<br>
The pass criterion is the same for every scenario:
- no RCP failure reported by `otbr-agent`
- no stuck RCP
- the device stays reachable after the load stops.

Thread packet loss under BLE load is recorded but is not a pass criterion: it depends on the radio
arbitration in the NBU.

| Test | Result |
|---|---|
| BLE commissioning of a new device while commissioned devices exchange Matter commands over Thread | Test Pass|
| BLE scan of 20 s during a ping every 100 ms over Thread (reference) | Ping Losses observed around 35%|
| BLE scan of 20 s during large pings (`ping -s 1000`) over Thread | Ping Losses observed around 65%|

### MCXW72 Firmware Update (ROM ISP)

| Test | Result |
|---|---|
| ISP entry with `mcxw_isp --method sw`, `rblhost get-property 1` answers | Test Pass|
| ISP entry with `mcxw_isp` (pin), `rblhost get-property 1` answers | Test Pass|
| Application boot after `rblhost reset`, BLE, Thread and Matter functional | Test Pass|

### Matter OTA

| Test | Result |
|---|---|
| OTA update of MCXW72 application, NBU and host binaries, BLE and Thread functional | Test Pass Over The Air Transfer within 10-15 secs Update around a minute |

### Observation

-

## Related Documents

- [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md): build, programming, wiring, `muxd` and manual
  start of `btattach` and `otbr-agent`, manual Thread network creation.
- [mcxw72-ble-ot-rcp-MATTER.md](mcxw72-ble-ot-rcp-MATTER.md): systemd services, backbone interface,
  persistent Thread network, Matter commissioning and control.
- [mcxw72-ble-ot-rcp-OTA.md](mcxw72-ble-ot-rcp-OTA.md): MCXW72 firmware update from the i.MX93
  (manual ROM ISP update and automatic update over Matter OTA).
