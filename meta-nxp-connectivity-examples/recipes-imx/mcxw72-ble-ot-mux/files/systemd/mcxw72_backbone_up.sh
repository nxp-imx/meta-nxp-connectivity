#!/bin/sh
# SPDX-FileCopyrightText: Copyright 2026 NXP
# SPDX-License-Identifier: BSD-3-Clause
#
# Select and bring up the otbr-agent backbone interface (run by
# mcxw72-backbone.service).
#
# OTBR_BACKBONE_IF=auto (default):
#   1. Ethernet: the first interface of ETH_IFS with a carrier (cable
#      plugged) and an IPv4 address within ETH_WAIT seconds is used. Wi-Fi is
#      not started.
#   2. Otherwise Wi-Fi: load the mlan/moal driver, start wpa_supplicant with
#      WPA_CONF and udhcpc on WIFI_IF, wait up to WIFI_WAIT seconds for IPv4.
# OTBR_BACKBONE_IF=<ifname>: that interface is used. Wi-Fi is started only if
# it is WIFI_IF.
#
# The selected interface is written to BACKBONE_FILE as BACKBONE=<ifname>;
# mcxw72-otbr.service reads it for the -B and trel:// arguments.
#
# The Ethernet address is set by the system network configuration
# (systemd-networkd on the i.MX images). With ETH_DHCP=yes, udhcpc is started
# on the Ethernet interface when it has no address after ETH_WAIT seconds.

set -eu

[ -r /etc/default/mcxw72 ] && . /etc/default/mcxw72

OTBR_BACKBONE_IF=${OTBR_BACKBONE_IF:-auto}
ETH_IFS=${ETH_IFS:-"eth0 eth1"}
ETH_WAIT=${ETH_WAIT:-10}
ETH_DHCP=${ETH_DHCP:-no}
WIFI_IF=${WIFI_IF:-mlan0}
WIFI_MOD_PARA=${WIFI_MOD_PARA:-/lib/firmware/nxp/wifi_mod_para_IWxxx.conf}
WPA_CONF=${WPA_CONF:-/etc/mcxw72/wpa_supplicant.conf}
WIFI_WAIT=${WIFI_WAIT:-30}
# Wi-Fi power save delays the frames to the next beacon: about 330 ms per
# BDX block during a Matter OTA transfer. "off" disables it.
WIFI_POWER_SAVE=${WIFI_POWER_SAVE:-off}
BACKBONE_FILE=${BACKBONE_FILE:-/run/mcxw72-backbone}

log() {
	echo "mcxw72_backbone_up: $*"
}

die() {
	echo "mcxw72_backbone_up: $*" >&2
	exit 1
}

ipv4_of() {
	ip -4 addr show "$1" 2>/dev/null | awk '/inet / { print $2; exit }'
}

# Wait up to $2 seconds for an IPv4 address on $1.
wait_ipv4() {
	n=0
	while [ "$n" -lt "$2" ]; do
		[ -n "$(ipv4_of "$1")" ] && return 0
		sleep 1
		n=$((n + 1))
	done
	return 1
}

has_carrier() {
	[ "$(cat "/sys/class/net/$1/carrier" 2>/dev/null)" = "1" ]
}

select_backbone() {
	echo "BACKBONE=$1" > "$BACKBONE_FILE"
	log "backbone $1, $(ipv4_of "$1")"
	exit 0
}

# Ethernet: returns only if $1 cannot be used.
try_eth() {
	[ -e "/sys/class/net/$1" ] || return 0
	ip link set "$1" up 2>/dev/null || return 0
	# The PHY needs a few seconds to report the link after "up".
	n=0
	while ! has_carrier "$1"; do
		n=$((n + 1))
		[ "$n" -gt 5 ] && return 0
		sleep 1
	done
	if wait_ipv4 "$1" "$ETH_WAIT"; then
		select_backbone "$1"
	fi
	if [ "$ETH_DHCP" = "yes" ]; then
		pkill -f "udhcpc .*-i *$1" 2>/dev/null || true
		udhcpc -b -i "$1" -p "/run/udhcpc.$1.pid" >/dev/null 2>&1 || true
		wait_ipv4 "$1" "$ETH_WAIT" && select_backbone "$1"
	fi
	log "$1: link up but no IPv4 address"
}

start_wifi() {
	[ -r "$WPA_CONF" ] || die "missing $WPA_CONF"

	# The modules are out-of-tree, in /lib/modules/<kernel>/updates.
	moddir=/lib/modules/$(uname -r)/updates
	if ! grep -q "^mlan " /proc/modules; then
		insmod "$moddir/mlan.ko" || die "insmod mlan.ko failed"
	fi
	if ! grep -q "^moal " /proc/modules; then
		insmod "$moddir/moal.ko" mod_para="$WIFI_MOD_PARA" ||
			die "insmod moal.ko failed"
	fi

	# The interface appears a short time after moal is loaded.
	n=0
	while [ ! -e "/sys/class/net/$WIFI_IF" ]; do
		n=$((n + 1))
		[ "$n" -gt 10 ] && die "$WIFI_IF not found"
		sleep 1
	done
	ip link set "$WIFI_IF" up

	pkill -f "wpa_supplicant .*-i *$WIFI_IF" 2>/dev/null || true
	wpa_supplicant -B -i "$WIFI_IF" -c "$WPA_CONF" ||
		die "wpa_supplicant failed"

	# udhcpc stays in the background to renew the lease.
	pkill -f "udhcpc .*-i *$WIFI_IF" 2>/dev/null || true
	udhcpc -b -i "$WIFI_IF" -p "/run/udhcpc.$WIFI_IF.pid" >/dev/null 2>&1 ||
		die "udhcpc failed"

	wait_ipv4 "$WIFI_IF" "$WIFI_WAIT" ||
		die "no IPv4 address on $WIFI_IF after $WIFI_WAIT s"
	# Set after the association: the driver can reset it on connect.
	iw dev "$WIFI_IF" set power_save "$WIFI_POWER_SAVE" ||
		log "$WIFI_IF: power_save $WIFI_POWER_SAVE failed"
	select_backbone "$WIFI_IF"
}

rm -f "$BACKBONE_FILE"

if [ "$OTBR_BACKBONE_IF" = "auto" ]; then
	for eth in $ETH_IFS; do
		try_eth "$eth"
	done
	log "no Ethernet link, using Wi-Fi"
	start_wifi
fi

if [ "$OTBR_BACKBONE_IF" = "$WIFI_IF" ]; then
	start_wifi
fi

try_eth "$OTBR_BACKBONE_IF"
die "no IPv4 address on $OTBR_BACKBONE_IF"
