SUMMARY = "MCXW72 HCI/Spinel single-UART multiplexer daemon (muxd)"
DESCRIPTION = "Userspace daemon that lets a single physical UART between a Linux \
host (i.MX) and an MCXW72 carry both BLE HCI (H4) consumed by BlueZ and \
OpenThread Spinel (HDLC) consumed by ot-daemon. Ships a C implementation (muxd)."
HOMEPAGE = "https://www.nxp.com"
SECTION = "connectivity"

LICENSE = "CLOSED"

SRC_URI = " \
    file://src/muxd.c \
    file://src/port_linux.c \
    file://src/port_linux.h \
    file://src/mcxw_isp.c \
    file://src/version_check.c \
    file://src/version_check.h \
    file://src/shared/uart_mux.c \
    file://src/shared/uart_mux_int.h \
    file://src/shared/hci_bridge.c \
    file://src/shared/hci_bridge.h \
    file://src/shared/spinel_bridge.c \
    file://src/shared/spinel_bridge.h \
    file://src/shared/bridge_port.h \
    file://Makefile \
    file://VERSION \
    file://mcxw72-ble-ot-rcp-README.md \
    file://mcxw72-ble-ot-rcp-MATTER.md \
    file://mcxw72-ble-ot-rcp-OTA.md \
    file://mcxw72_binaries/mcxw72_nbu_dyn_full.bin \
    file://mcxw72_binaries/zephyr.elf \
    file://mcxw72_binaries/zephyr.bin \
    file://systemd/mcxw72.target \
    file://systemd/mcxw72-muxd.service \
    file://systemd/mcxw72-btattach.service \
    file://systemd/mcxw72-otbr.service \
    file://systemd/mcxw72-thread.service \
    file://systemd/mcxw72.default \
    file://systemd/thread.conf \
    file://systemd/mcxw72_thread_up.sh \
    file://systemd/mcxw72-backbone.service \
    file://systemd/mcxw72_backbone_up.sh \
    file://systemd/wpa_supplicant.conf \
    file://ota/mcxw_ota.sh \
    file://ota/mcxw_ota_provider.sh \
    file://ota/mcxw_ota_pack.sh \
"

# Matter OTA of the MCXW72: mcxw_ota.sh flashes through the ROM ISP with
# rblhost. chip-ota-requestor-app / chip-ota-provider-app / chip-tool come
# from the Matter image (meta-nxp-connectivity examples) and are not pulled here.
RDEPENDS:${PN} += "rblhost"

inherit deploy systemd

SYSTEMD_SERVICE:${PN} = "mcxw72.target mcxw72-backbone.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

S = "${UNPACKDIR}"

# Build the C daemon
do_compile() {
    oe_runmake CC="${CC}" CFLAGS="${CFLAGS}" LDFLAGS="${LDFLAGS}"
}

do_install() {
    # C daemon
    install -d ${D}${sbindir}
    install -m 0755 ${S}/muxd ${D}${sbindir}/muxd
    install -m 0755 ${S}/mcxw_isp ${D}${sbindir}/mcxw_isp
    install -m 0755 ${S}/systemd/mcxw72_thread_up.sh ${D}${sbindir}/mcxw72_thread_up.sh
    install -m 0755 ${S}/systemd/mcxw72_backbone_up.sh ${D}${sbindir}/mcxw72_backbone_up.sh

    # Matter OTA scripts (requestor and provider sides)
    install -m 0755 ${S}/ota/mcxw_ota.sh ${D}${sbindir}/mcxw_ota.sh
    install -m 0755 ${S}/ota/mcxw_ota_provider.sh ${D}${sbindir}/mcxw_ota_provider.sh

    # systemd units
    install -d ${D}${systemd_system_unitdir}
    for u in mcxw72.target mcxw72-muxd.service mcxw72-btattach.service \
             mcxw72-otbr.service mcxw72-thread.service mcxw72-backbone.service; do
        install -m 0644 ${S}/systemd/$u ${D}${systemd_system_unitdir}/$u
    done

    # Configuration. thread.conf holds the network key: root only.
    install -d ${D}${sysconfdir}/default
    install -m 0644 ${S}/systemd/mcxw72.default ${D}${sysconfdir}/default/mcxw72
    install -d -m 0700 ${D}${sysconfdir}/mcxw72
    install -m 0600 ${S}/systemd/thread.conf ${D}${sysconfdir}/mcxw72/thread.conf
    install -m 0600 ${S}/systemd/wpa_supplicant.conf ${D}${sysconfdir}/mcxw72/wpa_supplicant.conf
}

FILES:${PN} += " \
    ${sbindir}/muxd \
    ${sbindir}/mcxw_isp \
    ${sbindir}/mcxw72_thread_up.sh \
    ${sbindir}/mcxw72_backbone_up.sh \
    ${sbindir}/mcxw_ota.sh \
    ${sbindir}/mcxw_ota_provider.sh \
    ${systemd_system_unitdir} \
    ${sysconfdir}/default/mcxw72 \
    ${sysconfdir}/mcxw72 \
"

# Keep local edits of the configuration across package upgrades.
CONFFILES:${PN} = " \
    ${sysconfdir}/default/mcxw72 \
    ${sysconfdir}/mcxw72/thread.conf \
    ${sysconfdir}/mcxw72/wpa_supplicant.conf \
"

# Stage the READMEs and MCXW72 flash binaries into the build's deploy directory
# (DEPLOY_DIR_IMAGE/mcxw72-ble-ot-mux). These are intentionally NOT added to
# FILES:${PN}, so they never end up in the i.MX rootfs image; they are only
# available on the build host for flashing the FRDM-MCXW72 board.
do_deploy() {
    install -d ${DEPLOYDIR}/mcxw72-ble-ot-mux
    install -m 0644 ${S}/mcxw72-ble-ot-rcp-README.md \
        ${DEPLOYDIR}/mcxw72-ble-ot-rcp-README.md
    install -m 0644 ${S}/mcxw72-ble-ot-rcp-MATTER.md \
        ${DEPLOYDIR}/mcxw72-ble-ot-rcp-MATTER.md
    install -m 0644 ${S}/mcxw72-ble-ot-rcp-OTA.md \
        ${DEPLOYDIR}/mcxw72-ble-ot-rcp-OTA.md
    install -m 0644 ${S}/mcxw72_binaries/mcxw72_nbu_dyn_full.bin \
        ${DEPLOYDIR}/mcxw72-ble-ot-mux/mcxw72_nbu_dyn_full.bin
    install -m 0644 ${S}/mcxw72_binaries/zephyr.elf \
        ${DEPLOYDIR}/mcxw72-ble-ot-mux/zephyr.elf
    install -m 0644 ${S}/mcxw72_binaries/zephyr.bin \
        ${DEPLOYDIR}/mcxw72-ble-ot-mux/zephyr.bin
    # OTA image packer runs on the build PC (needs connectedhomeip).
    install -m 0755 ${S}/ota/mcxw_ota_pack.sh \
        ${DEPLOYDIR}/mcxw72-ble-ot-mux/mcxw_ota_pack.sh
}
addtask deploy after do_compile before do_build

