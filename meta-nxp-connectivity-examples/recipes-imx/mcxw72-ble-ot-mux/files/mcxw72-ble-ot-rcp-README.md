# MCXW72 BLE + OpenThread RCP RFP

This package is documented in three files:

- [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md): build, programming, wiring, `muxd` and manual
  start of `btattach` and `otbr-agent`, manual Thread network creation.
- [mcxw72-ble-ot-rcp-MATTER.md](mcxw72-ble-ot-rcp-MATTER.md): systemd services, backbone interface,
  persistent Thread network, Matter commissioning and control.
- [mcxw72-ble-ot-rcp-OTA.md](mcxw72-ble-ot-rcp-OTA.md): MCXW72 firmware update from the i.MX93
  (manual ROM ISP update and automatic update over Matter OTA).

## Table of Contents

- [MCXW72 BLE + OpenThread RCP RFP](#mcxw72-ble--openthread-rcp-rfp)
  - [Table of Contents](#table-of-contents)
  - [Overview](#overview)
  - [What's New in RFP](#whats-new-in-rfp)
  - [RFP Package Contents](#rfp-package-contents)
    - [Ready-to-use RFP: meta-nxp-connectivity](#ready-to-use-rfp-meta-nxp-connectivity)
    - [Zephyr patch (optional rebuild)](#zephyr-patch-optional-rebuild)
  - [Build the MCXW72 Firmware](#build-the-mcxw72-firmware)
    - [Get the sources](#get-the-sources)
    - [1. External crystal, standard](#1-external-crystal-standard)
    - [2. Internal FRO32K, standard](#2-internal-fro32k-standard)
    - [3. External crystal, diagnostic](#3-external-crystal-diagnostic)
    - [4. Internal FRO32K, diagnostic](#4-internal-fro32k-diagnostic)
    - [802.15.4 driver diagnostics](#802154-driver-diagnostics)
    - [Build options summary](#build-options-summary)
    - [Check the build](#check-the-build)
  - [MCXW72 Firmware Programming](#mcxw72-firmware-programming)
    - [Application firmware](#application-firmware)
    - [NBU firmware](#nbu-firmware)
  - [Physical Wiring (MCXW72 LPUART1 with RTS/CTS, ROM ISP control)](#physical-wiring-mcxw72-lpuart1-with-rtscts-rom-isp-control)
    - [Overlays](#overlays)
      - [LPUART0 reference overlay](#lpuart0-reference-overlay)
  - [MCXW72 Debug Console](#mcxw72-debug-console)
  - [Source Code and Linux Host Daemon (muxd)](#source-code-and-linux-host-daemon-muxd)
    - [Source Code Organization: Shared, Zephyr-Only and Linux-Only](#source-code-organization-shared-zephyr-only-and-linux-only)
      - [Shared sources (identical on Zephyr and Linux)](#shared-sources-identical-on-zephyr-and-linux)
      - [Zephyr-only sources](#zephyr-only-sources)
      - [Linux-only sources (i.MX93 host)](#linux-only-sources-imx93-host)
    - [Build muxd](#build-muxd)
    - [Run muxd](#run-muxd)
  - [Manual Host Start-up](#manual-host-start-up)
    - [Start btattach and otbr-agent](#start-btattach-and-otbr-agent)
    - [Create a Thread Network](#create-a-thread-network)
  - [Host/Firmware Version Check](#hostfirmware-version-check)
  - [NBU Firmware Version Check](#nbu-firmware-version-check)
    - [Origin of the EUI64](#origin-of-the-eui64)
    - [Location in flash](#location-in-flash)
    - [Procedure from the i.MX93](#procedure-from-the-imx93)
    - [Notes](#notes)
  - [On-Wire Frame Format](#on-wire-frame-format)
    - [Frame Layout](#frame-layout)
    - [FCS Coverage](#fcs-coverage)
    - [Channel Identifiers](#channel-identifiers)
    - [Field Details](#field-details)
    - [FCS Configuration](#fcs-configuration)
    - [Buffer Sizes](#buffer-sizes)
  - [RFP QA Validation Status - 4.5.0-rc2-rfp2 (Pass A and B)](#rfp-qa-validation-status---450-rc2-rfp2-pass-a-and-b)
    - [Host/Firmware Version Check](#hostfirmware-version-check-1)
    - [systemd Services and Thread Network](#systemd-services-and-thread-network)
    - [Matter Commissioning](#matter-commissioning)
    - [Matter Controller Operation](#matter-controller-operation)
    - [BLE and Thread Coexistence Stress](#ble-and-thread-coexistence-stress)
    - [MCXW72 Firmware Update (ROM ISP)](#mcxw72-firmware-update-rom-isp)
    - [Matter OTA](#matter-ota)
  - [Related Documents](#related-documents)

## Overview

This RFP package enables the MCXW72 to operate as an RCP connected to a Linux host over a single physical UART with HW flow control.

The UART transports both:

- **BLE HCI (H4)**, consumed by BlueZ (`btattach`)
- **OpenThread Spinel (HDLC)**, consumed by the OpenThread host in RCP mode

The provided `muxd` userspace daemon multiplexes and demultiplexes these logical interfaces over the physical UART. It opens the physical UART and creates two pseudo-terminals (PTYs). No kernel multiplexer module is required.

## What's New in RFP

Compared with PRC:

- **Source delivery**: the MCXW72 application sources are delivered as one
  Zephyr git patch,
  `0001-mcxw72-ble-ot-rcp-mux-nxp-v4.5.0-rc2.patch`,
  applied on the NXP Zephyr downstream release `nxp-v4.5.0-rc2`. See "Build the
  MCXW72 Firmware". The sample is `samples/net/openthread/ble_ot_rcp_mux`.
- **Release version**: `4.5.0-rc2-rfp2`, derived from the Zephyr downstream
  release and the RFP drop number. Firmware, `VERSION` and `muxd` must match.
- **NBU firmware**: new `mcxw72_nbu_dyn_full.bin` from the NBU 26.12.00
  release (MD5 `d60a3262b8253130d5ab234620542ae4`). Program it on every board.
- **IEEE 802.15.4 driver fixes**: the CCA waiter is released when the PHY
  aborts a sequence (no stuck RCP); TX and CCA confirm waits are bounded and
  report a diagnostic on timeout; the generated EUI-64 is kept across resets.
- **Clock**: internal FRO32K is the default 32 kHz source.
- **Debug build**: optional diagnostic overlay for radio debugging.
- **NBU version check**: the MCXW72 application and `muxd` compare the
  running NBU firmware with the NBU of the release. See "NBU Firmware
  Version Check".

## RFP Package Contents

The RFP has two parts:

1. **Ready-to-use RFP**: the `meta-nxp-connectivity` Yocto layer. It
   contains the three MCXW72 binaries and the i.MX93 host side. Program
   the three binaries on the MCXW72, build the i.MX93 image and deploy the
   host side. No MCXW72 build is needed.
2. **Zephyr patch**, delivered separately: to rebuild the MCXW72
   application binaries on the NXP Zephyr downstream (see "Build the
   MCXW72 Firmware").

### Ready-to-use RFP: meta-nxp-connectivity

Branch `imx_matter_2026_q3-mcxw72-rcp-ble` of `meta-nxp-connectivity`:

https://github.com/nxp-imx/meta-nxp-connectivity/tree/imx_matter_2026_q3-mcxw72-rcp-ble

```bash
git clone -b imx_matter_2026_q3-mcxw72-rcp-ble https://github.com/nxp-imx/meta-nxp-connectivity.git
```

Content of `meta-nxp-connectivity-examples/recipes-imx/mcxw72-ble-ot-mux/files/`:

MCXW72 binaries (`mcxw72_binaries/`), to program on the MCXW72 (see
"MCXW72 Firmware Programming"):

- `zephyr.elf`: MCXW72 application firmware for boards using the internal FRO32K (no external 32 kHz crystal). Program using J-Link.
- `zephyr.bin`: same application firmware as a raw binary, for `rblhost write-memory` from the i.MX93.
- `mcxw72_nbu_dyn_full.bin`: MCXW72 dynamic NBU firmware (MD5
  `d60a3262b8253130d5ab234620542ae4`).

i.MX93 host side, built with the i.MX93 image:

- `mux daemon`: C implementation of the Linux host UART multiplexer daemon.
- `mcxw_isp`: Linux host tool that puts the MCXW72 into ROM ISP mode for firmware update with `rblhost`.
- `systemd/`: systemd units (`mcxw72.target`, `mcxw72-muxd.service`,
  `mcxw72-btattach.service`, `mcxw72-otbr.service`, `mcxw72-thread.service`,
  `mcxw72-backbone.service`), `mcxw72.default` (`/etc/default/mcxw72`),
  `thread.conf` (`/etc/mcxw72/thread.conf`), `wpa_supplicant.conf`
  (`/etc/mcxw72/wpa_supplicant.conf`), `mcxw72_thread_up.sh` and
  `mcxw72_backbone_up.sh`.
- `VERSION`: release version shared by `muxd`, `mcxw_isp` and the MCXW72
  application.

### Zephyr patch (optional rebuild)

- `0001-mcxw72-ble-ot-rcp-mux-nxp-v4.5.0-rc2.patch`: Zephyr sources of the
  MCXW72 application, applied on the NXP Zephyr downstream release
  `nxp-v4.5.0-rc2`, to rebuild `zephyr.elf` and `zephyr.bin` (see "Build
  the MCXW72 Firmware"). Not part of `meta-nxp-connectivity`.

## Build the MCXW72 Firmware

The delivered `zephyr.elf` and `zephyr.bin` are the default build (internal
FRO32K, standard configuration). Rebuild only to change the 32 kHz clock or
to enable diagnostics.

### Get the sources

Prerequisites: a Zephyr development environment (west, Zephyr SDK, Python
requirements) as described in the
[Zephyr Getting Started Guide](https://docs.zephyrproject.org/latest/develop/getting_started/index.html).

Create a west workspace from the NXP Zephyr SDK manifest
([nxp-zephyr/nxp-zsdk](https://github.com/nxp-zephyr/nxp-zsdk), which pulls
[nxp-zephyr/nxp-zephyr](https://github.com/nxp-zephyr/nxp-zephyr) as the
`zephyr` repository) on release `nxp-v4.5.0-rc2`, then apply the patch on
the `zephyr` repository.

Host packages (Ubuntu): `git`, `cmake`, `ninja-build`, `python3-venv`,
`python3-pip`, `device-tree-compiler`, `wget`, `xz-utils`. Create a Python
virtual environment and install west:

```bash
python3 -m venv ~/mcxw72_venv
source ~/mcxw72_venv/bin/activate
pip install west
```

Create the workspace, apply the patch, install the Python requirements and
the Zephyr SDK:

```bash
west init -m https://github.com/nxp-zephyr/nxp-zsdk.git --mr nxp-v4.5.0-rc2 mcxw72_ws
cd mcxw72_ws
west update
west blobs fetch hal_nxp
cd zephyr
git am /path/to/0001-mcxw72-ble-ot-rcp-mux-nxp-v4.5.0-rc2.patch
cd ..
west packages pip --install
west sdk install
```

`west sdk install` downloads the Zephyr SDK (toolchains) when it is not
already installed. In every new shell, run
`source ~/mcxw72_venv/bin/activate` before `west`.

`git am` must end without error. On conflict, run `git am --abort` and check
that the workspace is on `nxp-v4.5.0-rc2`. The build commands below run from
the workspace top directory (`mcxw72_ws`).

Four builds are available: internal FRO32K (default) or external 32.768 kHz
crystal, each with the standard configuration (`prj.conf`) or the diagnostic
configuration (`prj.conf` + `overlay-diag.conf`).

| # | 32 kHz clock               | Configuration | Build directory                    |
|---|----------------------------|---------------|------------------------------------|
| 1 | External crystal           | Standard      | `build_ble_ot_rcp_mux_xtal`        |
| 2 | Internal FRO32K (default)  | Standard      | `build_ble_ot_rcp_mux`             |
| 3 | External crystal           | Diagnostic    | `build_ble_ot_rcp_mux_xtal_diag`   |
| 4 | Internal FRO32K (default)  | Diagnostic    | `build_ble_ot_rcp_mux_diag`        |

The internal FRO32K and the software ISP entry (`CONFIG_APP_ISP_SW_ENTRY`)
are enabled in `prj.conf`. With `CONFIG_APP_USE_INTERNAL_FRO32K` the
sample `CMakeLists.txt` applies `frdm_mcxw72_internal_fro32k_xtal.overlay`.
The overlay is selected before Kconfig runs, so the crystal build must
disable the FRO32K on the command line (`-DCONFIG_APP_USE_INTERNAL_FRO32K=n`),
not in a configuration file.

### 1. External crystal, standard

From the west workspace top directory, board with an external 32.768 kHz
crystal (FRDM-MCXW72 EVK):

```bash
west build -p -b frdm_mcxw72 zephyr/samples/net/openthread/ble_ot_rcp_mux \
    -d build_ble_ot_rcp_mux_xtal \
    -- -DCONFIG_APP_USE_INTERNAL_FRO32K=n
```

### 2. Internal FRO32K, standard

Board without an external 32.768 kHz crystal (internal FRO32K). This is the
default build and the `zephyr.elf` delivered in the package:

```bash
west build -p -b frdm_mcxw72 zephyr/samples/net/openthread/ble_ot_rcp_mux \
    -d build_ble_ot_rcp_mux
```

The overlay sets `osc32k-mode` to disabled, which makes the HAL define
`gBoardUseFro32k_d=1`. `CONFIG_APP_USE_INTERNAL_FRO32K` adds
`src/clock_fro32k.c`, which selects the FRO32K and disables the crystal
oscillator so that the NBU trims the FRO32K.

### 3. External crystal, diagnostic

```bash
west build -p -b frdm_mcxw72 zephyr/samples/net/openthread/ble_ot_rcp_mux \
    -d build_ble_ot_rcp_mux_xtal_diag \
    -- -DCONFIG_APP_USE_INTERNAL_FRO32K=n \
       -DEXTRA_CONF_FILE=overlay-diag.conf
```

### 4. Internal FRO32K, diagnostic

```bash
west build -p -b frdm_mcxw72 zephyr/samples/net/openthread/ble_ot_rcp_mux \
    -d build_ble_ot_rcp_mux_diag \
    -- -DEXTRA_CONF_FILE=overlay-diag.conf
```

`overlay-diag.conf` adds the shell on the debug console, a periodic
thread analyzer report (stack peaks and CPU load), debug logs compiled in
and enabled per module at runtime, OpenThread DEBG logs, a 32 KB log buffer
and deeper HCI and network queues. RAM use is about 70 % (49 % with
`prj.conf` only). `prj.conf` is not changed.

### 802.15.4 driver diagnostics

`CONFIG_IEEE802154_MCXW_DIAG` instruments the waits of the 802.15.4 driver
for the NBU TX and CCA confirms: unexpected confirm sequences and requests
refused by the NBU are logged, and in the default measure mode the confirm
latency and outcome counters are logged every 10 s
(`CONFIG_IEEE802154_MCXW_DIAG_PERIOD_S`). `CONFIG_IEEE802154_MCXW_DIAG_PROOF`
logs instead every 200 ms while a request is pending. It is not enabled by
`overlay-diag.conf` and needs no change in the NBU firmware. Add it to any
of the four builds, for example the internal FRO32K diagnostic build:

```bash
west build -p -b frdm_mcxw72 zephyr/samples/net/openthread/ble_ot_rcp_mux \
    -d build_ble_ot_rcp_mux_diag \
    -- -DEXTRA_CONF_FILE=overlay-diag.conf \
       -DCONFIG_IEEE802154_MCXW_DIAG=y
```

### Build options summary

| Option (after `--`)                     | Effect                                                    |
|-----------------------------------------|-----------------------------------------------------------|
| none                                    | Internal FRO32K, software ISP entry, standard logs        |
| `-DCONFIG_APP_USE_INTERNAL_FRO32K=n`    | External 32.768 kHz crystal, FRO32K overlay not applied   |
| `-DEXTRA_CONF_FILE=overlay-diag.conf`   | Shell, thread analyzer, debug logs, deeper queues         |
| `-DCONFIG_IEEE802154_MCXW_DIAG=y`       | 802.15.4 driver TX/CCA confirm diagnostics                |
| `-DCONFIG_IEEE802154_MCXW_DIAG_PROOF=y` | With the above: log every 200 ms while a request is pending |
| `-DCONFIG_APP_NBU_VERSION_STRICT=y`     | BLE and Thread disabled when the NBU is not the expected one |
| `-DCONFIG_APP_NBU_EXPECTED_VERSION=\"\"` | No NBU version check                                      |

`-DEXTRA_DTC_OVERLAY_FILE=frdm_mcxw72_internal_fro32k_xtal.overlay`,
`-DCONFIG_APP_USE_INTERNAL_FRO32K=y` and `-DCONFIG_APP_ISP_SW_ENTRY=y` are
no longer needed: they are the defaults. Always build with `-p` when the
32 kHz clock option changes, because its value is kept in the CMake cache.

### Check the build

Check which UART the build uses before flashing:

```bash
grep -E "zephyr,(console|uart-mux)" build_ble_ot_rcp_mux/zephyr/zephyr.dts
```

`serial@38000` is LPUART0, `serial@39000` is LPUART1.

## MCXW72 Firmware Programming

### Application firmware

Program the application firmware `zephyr.elf` for boards relying on the internal FRO32K using J-Link.
```bash
loadfile zephyr.elf
r
g
exit
```

Or from a build directory:

```bash
west flash -d build_ble_ot_rcp_mux --runner jlink
```

### NBU firmware

Program `mcxw72_nbu_dyn_full.bin` by following the official Zephyr FRDM-MCXW72 NBU flashing procedure:

[Zephyr FRDM-MCXW72 NBU flashing instructions](https://docs.zephyrproject.org/latest/boards/nxp/frdm_mcxw72/doc/index.html#nbu-flashing)

The MCXW72 application logs the NBU firmware version at boot on its debug
console (`NBU firmware version: <x.y.z> build: <n> tag: <tag> variant: <variant>
type: <type> sha: <sha>`). `muxd` prints the same string at start-up
(`[muxd] MCXW72 NBU ...`).

The NBU firmware must support both BLE and 802.15.4. It is not flashed by
`west flash`.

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
| - | GND           |      | J6 GND              | 6                | GND                    |                    |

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

### Overlays

With the default overlay, the two UARTs of the MCXW72 have separate roles:

- LPUART0 (PTA16/PTA17, J5 RX/TX): debug console, shell and logs.
- LPUART1 (RX/TX PTC2/PTC3, RTS/CTS PTB5/PTB4): uart_mux channel to `muxd`
  on the i.MX93.

Overlay files in `boards/`:

- `boards/frdm_mcxw72.overlay`: uart_mux on LPUART1 with RTS/CTS, the wiring
  above. This is the overlay used by every build and by the delivered
  `zephyr.elf`.
- `boards/frdm_mcxw72_LPUART0.overlay`: reference only, not built and not
  supported. See below.

#### LPUART0 reference overlay

`boards/frdm_mcxw72_LPUART0.overlay` is not applied by the build. It is
delivered to show what changes when uart_mux moves from LPUART1 to LPUART0.
Compare it with `boards/frdm_mcxw72.overlay`:

| Item                | `frdm_mcxw72.overlay`          | `frdm_mcxw72_LPUART0.overlay` |
|---------------------|--------------------------------|-------------------------------|
| uart_mux UART       | LPUART1 (`serial@39000`)       | LPUART0 (`serial@38000`)      |
| RX/TX pins          | PTC2/PTC3 (ROM ISP pins)       | PTA16/PTA17 (J5 RX/TX)        |
| Flow control        | RTS/CTS on PTB5/PTB4           | none                          |
| Baud rate           | 921600                         | 921600                        |
| Debug console       | LPUART0, external USB-UART     | J14 MCU-Link VCOM             |
| `lpi2c1`            | disabled (frees PTB4/PTB5)     | unchanged                     |
| `muxd` option       | default (CRTSCTS)              | would need `--no-flow`        |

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

- On the host: `minicom -D /dev/ttyUSB0 -b 115200` (adjust the device).
- Logs are also sent to RTT (`CONFIG_LOG_BACKEND_RTT`), readable through the
  J-Link without the adapter.
- Diagnostic builds only, shell commands:

| Command                | Description                                    |
|------------------------|------------------------------------------------|
| `rcp report`           | Show the thread analyzer report interval       |
| `rcp report <1..3600>` | Set the report interval in seconds (boot: 60)  |
| `rcp report off`       | Stop the periodic report                       |
| `rcp report now`       | Print one report immediately                   |
| `rcp otlog [<level>]`  | Show or set the OpenThread log level (`crit`, `warn`, `note`, `info`, `debg`) |
| `rcp nbu`              | NBU firmware version read at boot              |
| `kernel thread stacks` | Stack usage of every thread                    |
| `log enable dbg <mod>` | Enable debug logs of one module                |

  Enable debug logs on one module at a time: debug logs on the Bluetooth
  host or HCI driver modules can overflow the HCI RX queue.

  Diagnostic builds compile every module at debug level, including the
  OpenThread stack and the application modules. All of them start at INFO:
  the shell and RTT log backends start at INFO
  (`CONFIG_SHELL_BACKEND_SERIAL_LOG_LEVEL_INF`,
  `CONFIG_LOG_RUNTIME_DEFAULT_LEVEL=3`), and `main.c` sets the OpenThread
  stack to INFO. `log status` shows the current and built-in level of each
  module. Debug logs are enabled at runtime:

  - `log enable dbg <module>` for one Zephyr module, `log enable inf
    <module>` to go back. `log status` lists the module names, for example
    `ieee802154_mcxw`, `net_otPlat_radio`, `net_openthread_platform`,
    `ot_rcp_transport`, `hci_transport`, `uart_mux_port`, `ble_coex`,
    `bt_hci_raw`, `bt_driver`.
  - `rcp otlog debg` for the OpenThread stack, `rcp otlog info` to go back.

## Source Code and Linux Host Daemon (muxd)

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

### Source Code Organization: Shared, Zephyr-Only and Linux-Only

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

Zephyr location of the shared sources (after applying the patch):
`subsys/uart_mux/uart_mux.c`, `subsys/uart_mux/uart_mux_int.h` and
`samples/net/openthread/ble_ot_rcp_mux/shared/`. They are identical to the
recipe `src/shared/`: a change must be made in both copies.

#### Zephyr-only sources

Provided by the Zephyr patch. Located in `samples/net/openthread/ble_ot_rcp_mux/` unless noted.

| File | Role |
|---|---|
| `src/port_zephyr.c` / `src/port_zephyr.h` | Zephyr OS port: LPUART1 driver, work queues, locks, feeds `uart_mux` |
| `src/hci_transport.c` | Connects the BLE channel to the Zephyr raw HCI controller |
| `src/ot_rcp_transport.c` | Connects the Thread channel to the OpenThread RCP (Spinel HDLC) |
| `src/main.c` | Application start-up: initializes uart_mux, the bridges and both stacks |
| `src/ble_coex.c` / `src/ble_coex.h` | BLE/802.15.4 radio coexistence helpers |
| `src/clock_fro32k.c` | Internal FRO32K clock setup (boards without a 32 kHz crystal) |
| `src/nxp_vendor_hook.cpp` | NXP OpenThread vendor Spinel hooks |
| `src/isp_request.c` | Software ISP entry: "enter ISP" request on the OTA channel, ACK, ROM API `runBootloader()` (`CONFIG_APP_ISP_SW_ENTRY`) |
| `src/version_request.c` | Version answer on the control channel: compares the host version, logs a mismatch, answers the NBU version request (`CONFIG_APP_VERSION_QUERY`) |
| `src/nbu_info.c` / `src/nbu_info.h` | Reads the NBU firmware version at boot with `PLATFORM_GetNbuInfo()` and logs it (`CONFIG_APP_NBU_INFO`) |
| `VERSION` | Application version (`APP_VERSION_STRING`), must match the recipe `VERSION` |
| `src/rcp_shell.c` | Diagnostic builds only: `rcp report`, `rcp otlog` and `rcp nbu` shell commands, periodic thread analyzer report |
| `CMakeLists.txt`, `Kconfig`, `prj.conf` | Build and configuration of the sample |
| `overlay-diag.conf` | Diagnostic configuration: shell, diagnostics, larger logs and queues |
| `boards/*.overlay`, `frdm_mcxw72_internal_fro32k_xtal.overlay` | Pin mux and FRO32K variants |
| `subsys/uart_mux/CMakeLists.txt`, `subsys/uart_mux/Kconfig` | Zephyr build glue for the shared `uart_mux.c` |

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

### Build muxd

The C daemon is split into a thin wire-up (`src/muxd.c`), a Linux OS port
(`src/port_linux.c`), and the shared wire-protocol logic (`src/shared/`). Use
the supplied Makefile to build all of them:

```bash
make
```

### Run muxd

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
| `--no-flow` | Disable RTS/CTS. Not used with this firmware |
| `--sched N` | Egress scheduler profile: `0` STRICT BLE>Thread (default), `1` WRR 3:1, `2` STRICT Thread>BLE, `3` COEX-SAFE WRR BLE:Thread 2:1 (recommended for BLE and Thread traffic at the same time) |
| `--link-dir DIR` | Create `DIR/ble` and `DIR/thread` links to the PTYs, then `DIR/ready`. They are removed when `muxd` stops |
| `--strict-nbu` | Exit with code 4 when the NBU is not the expected one or its version is unknown (see "NBU Firmware Version Check") |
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

```bash
btattach -B /dev/pts/0 -P h4 &
otbr-agent -I wpan0 -B <backbone> \
    'spinel+hdlc+uart:///dev/pts/1?uart-baudrate=921600' trel://<backbone> &
```

## Host/Firmware Version Check

`muxd`, `mcxw_isp` and the MCXW72 application are built from the same
release version, `4.5.0-rc2-rfp2`. Before starting the mux, `muxd` sends a
version request on the control channel `0x03` and compares the answer:

```text
[muxd] MCXW72 version 4.5.0-rc2-rfp2 matches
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
| NBU answer (MCXW72 to host) | `'V' 'E' 'R' 0x82` + status (`0` expected NBU, `1` not available, `2` unexpected NBU, `3` unexpected NBU, BLE and Thread blocked) + NBU version string |

After the version check, `muxd` asks for the NBU firmware version and prints
it:

```text
[muxd] MCXW72 NBU version: 1.2.3 build: 4 tag: <tag> variant: <variant> type: <type> sha: <sha>
```

If the MCXW72 does not answer this request (application from an older
release), `muxd` prints `[muxd] MCXW72 NBU unknown (no answer)` and starts
normally.

## NBU Firmware Version Check

The MCXW72 application is built with the NBU version of the release,
`CONFIG_APP_NBU_EXPECTED_VERSION="1.9.41 d8d0a414cd25fe28"`
(`<major>.<minor>.<patch>`, optionally followed by a space and the 16-digit
NBU sha). At boot it compares it with the version read from the NBU:

```text
NBU version 1.9.41 d8d0a414cd25fe28 matches
```

On a difference it logs
`NBU version mismatch: running <x.y.z sha>, expected <x.y.z sha>`. An empty
`CONFIG_APP_NBU_EXPECTED_VERSION` disables the check.

| Firmware option | NBU different from the expected one |
|---|---|
| default | Error logged, BLE and Thread run normally. The NBU answer status is `2` |
| `CONFIG_APP_NBU_VERSION_STRICT=y` | Error logged (`unexpected NBU firmware: BLE and Thread disabled`). The THREAD (`0x01`) and BLE (`0x02`) mux channels are blocked. The control channel (`0x03`) and the OTA channel (`0x05`) stay open, so the version query and the software ISP entry still work to flash the right NBU. The NBU answer status is `3` |

On the host, `muxd` prints the result of the NBU answer:

| NBU answer | `muxd` default | `muxd --strict-nbu` |
|---|---|---|
| `0` expected NBU | `[muxd] MCXW72 NBU <version> matches`, starts | same |
| `1` not available, or no answer | Warning, starts | Error, exits with code 4 |
| `2` unexpected NBU | Warning, starts | Error, exits with code 4 |
| `3` BLE and Thread blocked | Error, exits with code 4 | same |

On exit code 4, `muxd` prints `Flash the NBU firmware delivered with release
<version> (mcxw72_nbu_dyn_full.bin). muxd does not start.` systemd does not
restart `muxd` on exit code 4 (`RestartPreventExitStatus=3 4`). Flash the
NBU of the release (see "NBU firmware" and `mcxw72-ble-ot-rcp-OTA.md`), then
`systemctl restart mcxw72.target`. To use `--strict-nbu` with systemd, add it
to `MUXD_OPTS` in `/etc/default/mcxw72`.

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

For this RFP package, the default FCS configuration used by the supplied `muxd` implementation is:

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

## RFP QA Validation Status - 4.5.0-rc2-rfp2

The RFP release 4.5.0-rc2-rfp2 was evaluated using the following QA test scenarios.

Test setup: FRDM-IMX93 (Linux 6.18, `muxd` 4.5.0-rc2-rfp2) with FRDM-MCXW72

### Host/Firmware Version Check

| Test | Result |
|---|---|
| Same version on host and MCXW72: `muxd` starts | **PASS**. |
| Different version on the MCXW72: `muxd` exits with code 3 | **PASS**. |
| Release NBU: MCXW72 logs `NBU version matches`, `muxd` logs `MCXW72 NBU matches` | **PASS** |
| Strict build with a wrong expected NBU: BLE and Thread blocked, `muxd` exits with code 4, ISP entry and reflash still work | **PASS**. |

### systemd Services and Thread Network

| Test | Result |
|---|---|
| After boot, `mcxw72.target` active, `hci0` UP, Thread attached | **PASS**. Stack healthy 28 s after boot, Thread leader, same dataset. |
| After `systemctl restart mcxw72.target` or reboot, same Thread network | **PASS**. Same dataset, extended address, PAN ID, name and channel. `"Thread leader (resumed)"`. Stack back in 5 s (restart) and 28 s (reboot). |

### Matter Commissioning

| Test | Result |
|---|---|
| Commissioning success rate | **258 of 260 (99.2%)**: 108 of 110 in a pairing loop plus 150 of 150 in a stress run. Median 9.4 s, p95 10.8 s, max 26.4 s. |

### Matter Controller Operation

After successful commissioning:

| Test | Result |
|---|---|
| Device remains in the Matter fabric | **PASS**. |
| Read and write operations | **PASS**. |
| Fast and large attribute reads | **PASS**. 50 single reads: 0 failed (49 s). 100 reads in one session: 0 failed (8 s). |

### BLE and Thread Coexistence Stress

Pass criterion for every scenario: no RCP failure reported by `otbr-agent`, no stuck RCP, the device stays reachable after the load stops.
Thread packet loss under BLE load is recorded but is not a pass criterion.

| Test | Result |
|---|---|
| BLE scan of 20 s during a ping every 100 ms over Thread (reference) | **PASS on the criterion**: 4 runs, |
| BLE scan of 20 s during large pings (`ping -s 1000`) over Thread | **PASS on the criterion**: 3 runs, device reachable after. Loss 84 to 85% (49% without a scan). |

### MCXW72 Firmware Update (ROM ISP)

| Test | Result |
|---|---|
| ISP entry with `mcxw_isp --method sw`, `rblhost get-property 1` answers | **PASS**. |
| ISP entry with `mcxw_isp` (pin), `rblhost get-property 1` answers | **PASS**. |
| Application boot after `rblhost reset`, BLE, Thread and Matter functional | **PASS**. |

### Matter OTA

| Test | Result |
|---|---|
| OTA update of MCXW72 application, NBU and host binaries, BLE and Thread functional | **PASS**. |

## Related Documents

- [mcxw72-ble-ot-rcp-README.md](mcxw72-ble-ot-rcp-README.md): build, programming, wiring, `muxd` and manual
  start of `btattach` and `otbr-agent`, manual Thread network creation.
- [mcxw72-ble-ot-rcp-MATTER.md](mcxw72-ble-ot-rcp-MATTER.md): systemd services, backbone interface,
  persistent Thread network, Matter commissioning and control.
- [mcxw72-ble-ot-rcp-OTA.md](mcxw72-ble-ot-rcp-OTA.md): MCXW72 firmware update from the i.MX93
  (manual ROM ISP update and automatic update over Matter OTA).
