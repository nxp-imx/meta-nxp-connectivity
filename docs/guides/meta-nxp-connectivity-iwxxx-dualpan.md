# IWxxx Thread and Zigbee Dualpan Solution in NXP i.MX Matter

## Table of contents

[**Introduction**](#introduction)<br>
[**IWxxx Dualpan architecture**](#iwxxx-dualpan-architecture)<br>
[**IWxxx Zigbee stack and examples**](#iwxxx-zigbee-stack-and-examples)<br>
[**Matter to Zigbee bridge example**](#matter-to-zigbee-bridge-example)<br>

## Introduction
The IWxxx NXP chipsets (IW612, IW610) feature, a highly integrated 2.4/5 GHz dual-band 1x1 Wi-Fi 6, Bluetooth/Bluetooth Low Energy 5.4, and 802.15.4 tri-radio single-chip solution.<br>
[NXP i.MX meta-nxp-connectivity Yocto layer](https://github.com/nxp-imx/meta-nxp-connectivity/tree/master) provides Yocto recipes to enable Matter, OpenThread, and Zigbee for i.MX MPU.<br>
The prerequisite is to follow the [instructions](https://github.com/nxp-imx/meta-nxp-connectivity/tree/master?tab=readme-ov-file#How-to-build-the-Yocto-image) to first build the complete **i.MX Matter** image.

The following sections specifically describe how to experiment with Zigbee & Thread Dualpan features using 3-radio IWxxx NXP chipsets, for example, IW612 or IW610.<br>
The dedicated IWxxx Zigbee stack and examples are introduced first.<br>
The last section details a complete IWxxx Dualpan example on i.MX: Matter to Zigbee Bridge application.<br>

## IWxxx Dualpan architecture

![i.MX Dualpan IWxxx](../images/zigbee/iwxxx_dualpan_architecture.png)

Thread and Zigbee i.MX host applications run on top of a SPI multiplexer daemon called **zb_mux**.<br>
The zb_mux daemon uses the i.MX SPI kernel device to exchange Spinel messages with IWxxx firmware through SPI bus.<br>
The zb_mux daemon also creates two Virtual UART devices that both Zigbee and Thread applications use to communicate seamlessly with the IWxxx firmware.<br>

## IWxxx Zigbee stack and examples
Meta-nxp-connectivity comes with a certified Zigbee stack for IWxxx chipsets.<br>
It is provided by a single Yocto recipe:<br>

* [zigbee-rcp-sdk](https://github.com/nxp-imx/meta-nxp-connectivity/tree/master/meta-nxp-zigbee-rcp/recipes-zigbee-rcp-sdk): zb_mux daemon, IWxxx Zigbee stack header files and static libraries, Linux systemd services and scripts, IWxxx Zigbee stack Development Guide documentation, and C source code for example applications with Cmake build files.<br>

> **_NOTE:_**
Other important resources can be accessed from the NXP website. It requires a login and access to these resources:
The latest **IW612 Zigbee DualPan package** is available [SD-WLAN-UART-BT-SPI-OT-Zigbee-DualPAN-IW612-LNX_6_12_20-IMX8-18.99.3.p25.7-18.99.3.p25.7-MM6X18537.p9-GPL](https://www.nxp.com/webapp/sps/download/license.jsp?colCode=SD-WLAN-UART-BT-SPI-IW612-LNX_6_12_20-MM6X18537-GP&appType=file1&location=null&DOWNLOAD_ID=null).<br>
It includes:<br>
    - README_Zboss_package_for_Zigbee.txt
    - Example applications source code

### Zigbee SDK

Once the **i.MX Matter** image is built, all **zigbee-rcp-sdk** components can be found in the Yocto build folder.<br>
For example, for a *MACHINE=imx93evk-iwxxx-matter* build, the fetched nxp_zboss_libs_sdk repository is unpacked in *${MY_YOCTO}/bld-xwayland-imx93evk-iwxxx-matter/tmp/work/armv8a-poky-linux/zigbee-rcp-sdk/1.0/sources/zigbee-rcp-sdk-1.0/*.

**zigbee-rcp-sdk** recipe goal is to:

* Fetch and build the **nxp_zboss_libs_sdk** repository, which contains the Zigbee stack and example applications.<br>
* Apply patches to add and/or modify example applications (hello, cli_nxp, dualpan_nxp, and so on).<br>
* Install the zb_mux daemon and systemd Zigbee services on the i.MX Root file system.<br>
* Install Zigbee header files and static libraries in the Yocto build system to build Zigbee example applications.<br>
* Install IWxxx Zigbee stack Development Guide documentation.<br>
* Install example application executables in /usr/bin.<br>


### Zigbee examples

Example applications are included in the **nxp_zboss_libs_sdk** repository.<br>
The **zigbee-rcp-sdk** recipe applies patches to add and/or modify example applications.<br>

#### Create a Zigbee application

To develop a new Zigbee application, follow these steps:

**Step 1: Modify the fetched repository**

After the initial build, modify the fetched repository directly in the build directory:

```bash
cd ${MY_YOCTO}/bld-xwayland-imx93evk-iwxxx-matter/tmp/work/armv8a-poky-linux/zigbee-rcp-sdk/1.0/sources/zigbee-rcp-sdk-1.0
```

Create your application files:

```bash
mkdir -p examples/my_zigbee_gateway
cat << 'EOF' > examples/my_zigbee_gateway/CMakeLists.txt
#
# Copyright 2026 NXP
#
# NXP Proprietary. This software is owned or controlled by NXP and may only be
# used strictly in accordance with the applicable license terms.
#

cmake_minimum_required(VERSION 3.10.2)

project(my_zigbee_gateway)

# Build my_zigbee_gateway Coordinator executable
add_zigbee_executable(
    NAME my_zigbee_gw_zc
    ROLE COORDINATOR
    SOURCES 
        examples/my_zigbee_gateway/my_gw_zc.c
)
EOF
```

Create your application source files (my_gw_zc.c, and so on) with your custom implementation.<br>

**Step 2: Add your application to the build**

Edit the main CMakeLists.txt to include your application:

```bash
echo "include(\${CMAKE_CURRENT_SOURCE_DIR}/examples/my_zigbee_gateway/CMakeLists.txt)" >> CMakeLists.txt
```

**Step 3: Test the build**

Compile and test your application without creating a permanent patch:

```bash
cd ${MY_YOCTO}/bld-xwayland-imx93evk-iwxxx-matter
bitbake -fc compile zigbee-rcp-sdk
```

The application is built. Transfer the executable to your i.MX target and test:

```bash
ls -l tmp/work/armv8a-poky-linux/zigbee-rcp-sdk/1.0/build/my_zigbee_gw_zc
```

**Step 4: Create a patch (once testing is successful)**

Once your application is verified on the i.MX target, create a permanent patch as done in the existing 0001-Add-new-hello-Zigbee-application.patch.

```bash
cd ${MY_YOCTO}/sources/meta-nxp-connectivity/meta-nxp-zigbee-rcp/recipes-zigbee-rcp-sdk/files

cat << 'EOF' > 0002-Add-my-zigbee-gateway-application.patch
Upstream-Status: Inappropriate [new application]
From: Your Name <your.email@nxp.com>
Date: <date>
Subject: [PATCH] Add new my_zigbee_gateway application

--- a/CMakeLists.txt
+++ b/CMakeLists.txt
@@ -36,3 +36,4 @@ include(${CMAKE_CURRENT_SOURCE_DIR}/examples/r23_new_api/CMakeLists.txt)
 include(${CMAKE_CURRENT_SOURCE_DIR}/examples/hello/CMakeLists.txt)
 include(${CMAKE_CURRENT_SOURCE_DIR}/examples/cli_nxp/CMakeLists.txt)
 include(${CMAKE_CURRENT_SOURCE_DIR}/examples/dualpan_nxp/CMakeLists.txt)
+include(${CMAKE_CURRENT_SOURCE_DIR}/examples/my_zigbee_gateway/CMakeLists.txt)

--- /dev/null
+++ b/examples/my_zigbee_gateway/CMakeLists.txt
@@ -0,0 +1,18 @@
+#
+# Copyright 2026 NXP
+#
+# NXP Proprietary. This software is owned or controlled by NXP and may only be
+# used strictly in accordance with the applicable license terms.
+#
+
+cmake_minimum_required(VERSION 3.10.2)
+
+project(my_zigbee_gateway)
+
+add_zigbee_executable(
+    NAME my_zigbee_gw_zc
+    ROLE COORDINATOR
+    SOURCES 
+        examples/my_zigbee_gateway/my_gw_zc.c
+)
+
+--- /dev/null
+++ b/examples/my_zigbee_gateway/my_gw_zc.c
@@ -0,0 +1,xx @@
+/* Your application source code */
EOF
```

**Step 5: Add the patch to the recipe**

Add the new patch to the recipe file:

```bash
cd ${MY_YOCTO}/sources/meta-nxp-connectivity/meta-nxp-zigbee-rcp/recipes-zigbee-rcp-sdk
echo 'SRC_URI += "file://0002-Add-my-zigbee-gateway-application.patch"' >> ../zigbee-rcp-sdk.bb
```

**Step 6: Clean, build, and rebuild**

Perform a clean build and apply the patch:

```bash
cd ${MY_YOCTO}/bld-xwayland-imx93evk-iwxxx-matter
bitbake -fc cleanall zigbee-rcp-sdk
bitbake zigbee-rcp-sdk
```

**Step 7: Verify the final build**

Verify that your application is in the final install directory:

```bash
ls -l tmp/work/armv8a-poky-linux/zigbee-rcp-sdk/1.0/image/usr/bin/my_zigbee_gw_zc
```

The application is now ready to be deployed on the i.MX target.



## Matter to Zigbee bridge example

[MatterZigbeeRcp-bridge](https://github.com/NXP/matter/tree/v1.7-branch-imx_matter_2026_q4/examples/bridge-app/nxp/linux-M2ZigbeeRcp-bridge) application demonstrates the complete Matter example on i.MX 93 & IW612.<br>
![i.MX becomes a Matter to Zigbee Bridge](../images/zigbee/MatterToZigbee-Bridge.png)

The i.MX Matter image enables a complete Matter Controller to run on a single i.MX 93 and IW612 platform.<br>

* [Embedded Posix Openthread BorderRouter](https://github.com/nxp-imx/meta-nxp-connectivity/tree/master/meta-nxp-otbr/recipes-otbr/otbr-iwxxx) manages a Thread network and provides Ethernet or Wi-Fi network connectivity.<br>
* [Matter chip-tool](https://github.com/NXP/matter/tree/v1.7-branch-imx_matter_2026_q4/examples/chip-tool) is used to commission and control Matter wireless end-devices, either on Wi-Fi or on Thread networks.<br>
* [M2ZigbeeRcp-bridge](https://github.com/NXP/matter/tree/v1.7-branch-imx_matter_2026_q4/examples/bridge-app/nxp/linux-M2ZigbeeRcp-bridge#readme) is a Zigbee Coordinator allowing Zigbee end-devices to join, and transforming them into Matter bridged end-devices.<br>

> **_NOTE:_**
It is not recommended to modify the meta-nxp-connectivity native otbr-agent-iwxxx and chip-tool executables.<br>
**M2ZigbeeRcp-bridge** is an **example of a Matter to Zigbee bridge**.<br>
You can modify this application and improve its features as described in the [dynamic-endpoint-control](https://github.com/NXP/matter/blob/v1.7-branch-imx_matter_2026_q4/examples/bridge-app/nxp/linux-M2ZigbeeRcp-bridge/README.md#dynamic-endpoint-control) section.<br>
