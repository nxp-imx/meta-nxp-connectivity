#!/bin/sh
# SPDX-FileCopyrightText: Copyright 2026 NXP
# SPDX-License-Identifier: BSD-3-Clause
#
# Bring the Thread network up on otbr-agent (run by mcxw72-thread.service).
#
# Resume: if the active dataset stored by otbr-agent equals THREAD_DATASET
# and THREAD_CONF is unchanged since the last full sequence (md5 saved in
# THREAD_CONF_SUM), only ifconfig up and thread start are run. otbr-agent
# keeps its frame counters and key sequence from its persistent storage,
# so the other nodes do not reject its frames as replays.
#
# Full sequence (first boot, dataset or THREAD_CONF changed): factoryreset,
# extaddr, dataset fields from THREAD_CONF, mode, dataset commit active,
# ifconfig up, thread start. The full active dataset (dataset active -x) is
# saved to THREAD_DATASET and the md5 of THREAD_CONF to THREAD_CONF_SUM
# (mode 0600).
#
# The Thread variables (channel, panid, ...) are set by sourcing THREAD_CONF
# at run time, so shellcheck cannot see their assignment.
# shellcheck disable=SC1091,SC2154

set -eu

[ -r /etc/default/mcxw72 ] && . /etc/default/mcxw72

OT_CTL=${OT_CTL:-ot-ctl-iwxxx}
THREAD_CONF=${THREAD_CONF:-/etc/mcxw72/thread.conf}
THREAD_DATASET=${THREAD_DATASET:-/etc/mcxw72/thread-dataset.hex}
THREAD_CONF_SUM=${THREAD_CONF_SUM:-/etc/mcxw72/thread.conf.md5}

die() {
	echo "mcxw72_thread_up: $*" >&2
	exit 1
}

# Run one ot-ctl command, fail unless it reports Done.
otc() {
	out=$("$OT_CTL" "$@" 2>&1) || die "'$*' failed: $out"
	case "$out" in
	*Done*) ;;
	*) die "'$*' failed: $out" ;;
	esac
}

# Wait until otbr-agent answers on its control socket.
wait_agent() {
	i=0
	while [ "$i" -lt 30 ]; do
		if "$OT_CTL" state >/dev/null 2>&1; then
			return 0
		fi
		sleep 1
		i=$((i + 1))
	done
	die "otbr-agent not responding"
}

[ -r "$THREAD_CONF" ] || die "missing $THREAD_CONF"
# shellcheck disable=SC1090
. "$THREAD_CONF"

for v in channel panid extpanid networkname networkkey channelmask \
	securitypolicy wakeupchannel meshlocalprefix pskc activetimestamp \
	extaddr mode; do
	eval "[ -n \"\${$v:-}\" ]" || die "$v not set in $THREAD_CONF"
done

# Print the active dataset of otbr-agent as hex, empty if none.
active_hex() {
	h=$("$OT_CTL" dataset active -x 2>/dev/null | head -n 1 | tr -d '\r')
	case "$h" in
	"" | *[!0-9a-fA-F]*) h="" ;;
	esac
	echo "$h"
}

# Wait for the leader, router or child state, then exit.
wait_attached() {
	i=0
	while [ "$i" -lt 60 ]; do
		st=$("$OT_CTL" state 2>/dev/null | head -n 1 | tr -d '\r')
		case "$st" in
		leader | router | child)
			echo "mcxw72_thread_up: Thread $st ($1)"
			exit 0
			;;
		esac
		sleep 1
		i=$((i + 1))
	done
	die "Thread not attached after 60 s (state: ${st:-unknown})"
}

wait_agent

conf_sum=$(md5sum "$THREAD_CONF" | cut -d ' ' -f 1)
cur=$(active_hex)
saved=$(tr -d '\r\n' < "$THREAD_DATASET" 2>/dev/null || true)
saved_sum=$(tr -d '\r\n' < "$THREAD_CONF_SUM" 2>/dev/null || true)

if [ -n "$cur" ] && [ "$cur" = "$saved" ] && [ "$conf_sum" = "$saved_sum" ]; then
	# ifconfig up and thread start report Done also when already up.
	otc ifconfig up
	sleep 2
	otc thread start
	wait_attached resumed
fi

echo "mcxw72_thread_up: dataset or $THREAD_CONF changed, full sequence"
# factoryreset resets the stack before ot-ctl gets an answer: no "Done" is
# printed and ot-ctl may exit non-zero. Ignore its output and wait for the
# agent to answer again.
"$OT_CTL" factoryreset >/dev/null 2>&1 || true
sleep 2
wait_agent

otc extaddr "$extaddr"
otc dataset channel "$channel"
otc dataset panid "$panid"
otc dataset extpanid "$extpanid"
otc dataset networkname "$networkname"
otc dataset networkkey "$networkkey"
otc dataset channelmask "$channelmask"
# securitypolicy holds several words (e.g. "3600 onrc").
# shellcheck disable=SC2086
otc dataset securitypolicy $securitypolicy
otc dataset wakeupchannel "$wakeupchannel"
otc dataset meshlocalprefix "$meshlocalprefix"
otc dataset pskc "$pskc"
otc dataset activetimestamp "$activetimestamp"
otc mode "$mode"
otc dataset commit active

# Save the full active dataset and the md5 of THREAD_CONF, used at the next
# start to decide between resume and full sequence.
hex=$(active_hex)
if [ -z "$hex" ]; then
	echo "mcxw72_thread_up: could not read active dataset" >&2
	rm -f "$THREAD_CONF_SUM"
else
	mkdir -p "$(dirname "$THREAD_DATASET")" "$(dirname "$THREAD_CONF_SUM")"
	(
		umask 077
		echo "$hex" > "$THREAD_DATASET.tmp"
		echo "$conf_sum" > "$THREAD_CONF_SUM.tmp"
	)
	mv "$THREAD_DATASET.tmp" "$THREAD_DATASET"
	mv "$THREAD_CONF_SUM.tmp" "$THREAD_CONF_SUM"
fi

otc ifconfig up
sleep 2
otc thread start
wait_attached full
