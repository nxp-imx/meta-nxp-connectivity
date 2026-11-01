PN = "zigbee-coordinator"
SUMMARY = "Zigbee Coordinator Application"
DESCRIPTION = "This recipe builds the Zigbee Coordinator application from the specified Git repository."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "git://github.com/nxp-mcuxpresso/mcuxsdk-middleware-zigbee.git;branch=release/24.12.00-pvw2;protocol=https"
SRC_URI += "file://0001-fix-imx-build-error.patch"
SRCREV = "24281227192e4b2e090c5e1a4bedae55a9a537c4"

do_configure[network] = "1"

python() {
    http_proxy = d.getVar("http_proxy") or ""
    https_proxy = d.getVar("https_proxy") or ""

    d.setVar("MY_HTTP_PROXY", http_proxy)
    d.setVar("MY_HTTPS_PROXY", https_proxy)
}

inherit cmake
OECMAKE_SOURCEPATH = "${S}/examples/zigbee_coordinator/build_linux"
EXTRA_OECMAKE += "-DMACHINE_TYPE=imx8 -DCONFIG_MBEDTLS_SOURCE=GIT -DENABLE_TESTING=OFF -DENABLE_PROGRAMS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DFETCHCONTENT_FULLY_DISCONNECTED=OFF"
CFLAGS:append = " -Dbool=bool"

DEPENDS += " mbedtls "
RDEPENDS:${PN} += " mbedtls "

do_configure:prepend() {
    # Remove the in-source cache left by the previous recipe's cmake ./ build.
    rm -f ${OECMAKE_SOURCEPATH}/CMakeCache.txt
    rm -rf ${OECMAKE_SOURCEPATH}/CMakeFiles
    rm -f ${S}/platform/NCP_HOST/third_party/mbedtls/mbedtls_local-subbuild/CMakeCache.txt
    rm -rf ${S}/platform/NCP_HOST/third_party/mbedtls/mbedtls_local-subbuild/CMakeFiles
    local http_proxy="${MY_HTTP_PROXY}"
    local https_proxy="${MY_HTTPS_PROXY}"

    if [ -n "$http_proxy" ]; then
        export http_proxy
    fi
    if [ -n "$https_proxy" ]; then
        export https_proxy
    fi
}

INSANE_SKIP:${PN}-dbg += "buildpaths"
INSANE_SKIP:${PN} += "buildpaths"

do_install() {
    install -d ${D}${bindir}
    install -m 0755 ${B}/zb_coord_linux ${D}${bindir}/
}

FILES:${PN} += "${bindir}/zb_coord_linux"
