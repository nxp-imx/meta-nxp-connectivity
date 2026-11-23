SUMMARY = "rblhost - NXP MCU ROM bootloader host utility"
DESCRIPTION = "Command-line utility (Rust) implementing the NXP MCU bootloader \
(MCUboot/kboot) protocol, equivalent to blhost. Used on the i.MX93 to talk to \
the MCXW72 ROM ISP over UART (receive-sb-file of the application and NBU .sb3 \
images during OTA)."
HOMEPAGE = "https://github.com/nxp-mcuxpresso/rblhost"
SECTION = "devel"

LICENSE = "BSD-3-Clause"
LIC_FILES_CHKSUM = "file://LICENSE;md5=d6f9841e265591cde12d58fdccb787f2"

SRC_URI = "git://github.com/nxp-mcuxpresso/rblhost.git;protocol=https;branch=main"
# Tag v0.3.0
SRCREV = "8d41cd2f8ac2214cdde69b7fc2d1cd7b950f5f14"

require ${BPN}-crates.inc

inherit cargo cargo-update-recipe-crates pkgconfig

# hidapi (USB HID transport) links against libudev on Linux.
DEPENDS += "udev"

# Only the CLI is needed on target; stub_gen is a Python stub generator.
CARGO_BUILD_FLAGS += "--bin rblhost"

do_install() {
    install -d ${D}${bindir}
    install -m 0755 ${B}/target/${CARGO_TARGET_SUBDIR}/rblhost ${D}${bindir}/rblhost
}
