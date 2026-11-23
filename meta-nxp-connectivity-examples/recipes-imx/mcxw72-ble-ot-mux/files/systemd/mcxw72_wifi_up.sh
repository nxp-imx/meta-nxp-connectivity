#!/bin/sh
# SPDX-FileCopyrightText: Copyright 2026 NXP
# SPDX-License-Identifier: BSD-3-Clause
#
# Bring the Wi-Fi backbone interface up (run by mcxw72-wifi.service).
#
# Sequence: load the mlan/moal Wi-Fi driver (if not loaded), set WIFI_IF up,
# start wpa_supplicant with WPA_CONF, get an IPv4 address with udhcpc, then
# wait up to WIFI_WAIT seconds for the IPv4 address. otbr-agent uses this
# interface as backbone (OTBR_BACKBONE_IF), so mcxw72-otbr starts after it.
#
# btnxpuart (IW612 Bluetooth over UART) is not loaded by default: BLE comes
# from the MCXW72 through muxd and btattach (hci0).

set -eu

[ -r /etc/default/mcxw72 ] && . /etc/default/mcxw72

WIFI_IF=${WIFI_IF:-mlan0}
WIFI_MOD_PARA=${WIFI_MOD_PARA:-/lib/firmware/nxp/wifi_mod_para_IWxxx.conf}
WPA_CONF=${WPA_CONF:-/etc/mcxw72/wpa_supplicant.conf}
WIFI_WAIT=${WIFI_WAIT:-30}
WIFI_LOAD_BTNXPUART=${WIFI_LOAD_BTNXPUART:-no}
# Wi-Fi power save delays the frames to the next beacon: about 330 ms per
# BDX block during a Matter OTA transfer. "off" disables it.
WIFI_POWER_SAVE=${WIFI_POWER_SAVE:-off}

die() {
	echo "mcxw72_wifi_up: $*" >&2
	exit 1
}

has_ipv4() {
	ip -4 addr show "$WIFI_IF" 2>/dev/null | grep -q "inet "
}

[ -r "$WPA_CONF" ] || die "missing $WPA_CONF"

# Driver: the modules are out-of-tree, in /lib/modules/<kernel>/updates.
moddir=/lib/modules/$(uname -r)/updates
if ! grep -q "^mlan " /proc/modules; then
	insmod "$moddir/mlan.ko" || die "insmod mlan.ko failed"
fi
if ! grep -q "^moal " /proc/modules; then
	insmod "$moddir/moal.ko" mod_para="$WIFI_MOD_PARA" ||
		die "insmod moal.ko failed"
fi
if [ "$WIFI_LOAD_BTNXPUART" = "yes" ]; then
	modprobe btnxpuart || echo "mcxw72_wifi_up: modprobe btnxpuart failed" >&2
fi

# The interface appears a short time after moal is loaded.
i=0
while [ ! -e "/sys/class/net/$WIFI_IF" ]; do
	i=$((i + 1))
	[ "$i" -gt 10 ] && die "$WIFI_IF not found"
	sleep 1
done
ip link set "$WIFI_IF" up

# Restart wpa_supplicant on this interface only.
pkill -f "wpa_supplicant .*-i *$WIFI_IF" 2>/dev/null || true
wpa_supplicant -B -i "$WIFI_IF" -c "$WPA_CONF" ||
	die "wpa_supplicant failed"

# udhcpc stays in the background to renew the lease.
pkill -f "udhcpc .*-i *$WIFI_IF" 2>/dev/null || true
udhcpc -b -i "$WIFI_IF" -p "/run/udhcpc.$WIFI_IF.pid" >/dev/null 2>&1 ||
	die "udhcpc failed"

i=0
while [ "$i" -lt "$WIFI_WAIT" ]; do
	if has_ipv4; then
		# Set after the association: the driver can reset it on connect.
		iw dev "$WIFI_IF" set power_save "$WIFI_POWER_SAVE" ||
			echo "mcxw72_wifi_up: power_save $WIFI_POWER_SAVE failed" >&2
		addr=$(ip -4 addr show "$WIFI_IF" | awk '/inet / { print $2; exit }')
		echo "mcxw72_wifi_up: $WIFI_IF up, $addr"
		exit 0
	fi
	sleep 1
	i=$((i + 1))
done
die "no IPv4 address on $WIFI_IF after $WIFI_WAIT s"
