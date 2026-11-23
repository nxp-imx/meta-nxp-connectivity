#!/bin/sh
# SPDX-FileCopyrightText: Copyright 2026 NXP
# SPDX-License-Identifier: BSD-3-Clause
#
# Matter OTA of the MCXW72 (application + NBU) and of the host binaries
# (muxd, mcxw_isp) on the i.MX93 OTA requestor.
#
# 1. chip-ota-requestor-app downloads the image from the OTA provider. The
#    Linux OTA image processor strips the Matter OTA header, so the file
#    written to the download path is the payload tar built by
#    mcxw_ota_pack.sh (MANIFEST, nbu.bin, zephyr.bin, optional host.tar).
# 2. Every file listed in MANIFEST is checked against its MD5.
# 3. Anti-downgrade: the MANIFEST release number (number=, numeric
#    MAJOR.MINOR.PATCH.TWEAK) must not be lower than the installed one,
#    read from $WORK/last_ok/MANIFEST. The version string is a label and
#    is never compared. The MANIFEST nbu_version, if present, must not be
#    lower than the running NBU (last "[muxd] MCXW72 NBU version:" line).
#    -F skips this check.
# 4. host.tar, if present, is built in $WORK/build; both binaries must
#    report the MANIFEST version. On any failure nothing is changed.
# 5. mcxw72.target is stopped, the current host binaries are saved as
#    *_backup and the new ones installed.
# 6. The MCXW72 is put into ROM ISP with mcxw_isp, then rblhost writes the
#    NBU and application flash and resets.
# 7. mcxw72.target is started and checked: services active, muxd version
#    match, hci0 UP, Thread attached.
# 8. On failure the host binaries are restored from *_backup and the
#    MCXW72 is reflashed from $WORK/last_ok (saved after each success).

set -e

DISCRIMINATOR=18
UART=/dev/ttyLP4
BAUD=115200
ISP_ARGS="--method sw"
WORK=/root/mcxw_ota
SBIN=/usr/sbin
OT_CTL=ot-ctl-iwxxx
SKIP_DOWNLOAD=0
FORCE=0

[ -r /etc/default/mcxw72 ] && . /etc/default/mcxw72

usage() {
	echo "Usage: $0 [-d discriminator] [-u uart] [-g] [-f payload.tar] [-F]"
	echo "  -g  enter ISP with the BOOT_CONFIG/RESET_b pins (gpiochip0:5/6)"
	echo "  -f  skip the Matter download and flash an existing payload tar"
	echo "  -F  allow a downgrade (skip the version check)"
	exit 1
}

while getopts ":d:u:gf:F" opt; do
	case $opt in
	F) FORCE=1 ;;
	d) DISCRIMINATOR=$OPTARG ;;
	u) UART=$OPTARG ;;
	g) ISP_ARGS="--boot-gpio gpiochip0:5 --reset-gpio gpiochip0:6" ;;
	f) PAYLOAD=$OPTARG; SKIP_DOWNLOAD=1 ;;
	*) usage ;;
	esac
done

RB="rblhost -p $UART,$BAUD --"
X=$WORK/x
BUILD=$WORK/build
LAST_OK=$WORK/last_ok
mkdir -p "$WORK"
PAYLOAD=${PAYLOAD:-$WORK/payload.tar}

download() {
	rm -f "$PAYLOAD"
	# Fresh KVS: the requestor must be commissionable for the provider side.
	rm -rf /tmp/chip_kvs_requestor
	cmd="chip-ota-requestor-app --discriminator $DISCRIMINATOR \
		--secured-device-port 5560 --KVS /tmp/chip_kvs_requestor \
		--periodicQueryTimeout 60 --otaDownloadPath $PAYLOAD"
	echo "Executing: $cmd"
	$cmd 2>&1 | while IFS= read -r line; do
		echo "$line"
		case "$line" in
		*"OTA image downloaded to"*)
			sleep 2
			pkill -f chip-ota-requestor-app || true
			break
			;;
		esac
	done
	[ -s "$PAYLOAD" ]
}

# Extract the payload and check the MD5 of every file listed in MANIFEST.
check_payload() {
	rm -rf "$X"
	mkdir -p "$X"
	# The payload tar can be compressed by mcxw_ota_pack.sh -c.
	case $(od -An -tx1 -N6 "$PAYLOAD" | tr -d ' \n') in
	1f8b*) gzip -dc "$PAYLOAD" | tar xf - -C "$X" ;;
	fd377a585a00) xz -dc "$PAYLOAD" | tar xf - -C "$X" ;;
	*) tar xf "$PAYLOAD" -C "$X" ;;
	esac || { echo "Cannot extract $PAYLOAD"; return 1; }
	cat "$X/MANIFEST"
	VS=$(sed -n 's/^version=//p' "$X/MANIFEST")
	RN=$(sed -n 's/^number=//p' "$X/MANIFEST")
	[ -n "$VS" ] || { echo "No version in MANIFEST"; return 1; }
	for f in zephyr.bin nbu.bin; do
		grep -q "^$f " "$X/MANIFEST" || { echo "$f missing from MANIFEST"; return 1; }
	done
	while read -r f exp; do
		case "$f" in *=*) continue ;; esac
		[ -f "$X/$f" ] || { echo "Missing $f"; return 1; }
		got=$(md5sum "$X/$f" | cut -d' ' -f1)
		if [ "$exp" != "$got" ]; then
			echo "MD5 mismatch on $f: expected $exp, got $got"
			return 1
		fi
	done < "$X/MANIFEST"
	NVS=$(sed -n 's/^nbu_version=//p' "$X/MANIFEST")
	echo "Payload OK, version $VS"
}

# Return 0 if the dotted numeric version $1 is lower than $2. Fields are
# compared as integers, so 1.9.38 < 1.10.0 and 3.0.0.9 < 3.0.0.10.
ver_lt() {
	awk -v a="$1" -v b="$2" 'BEGIN {
		na = split(a, x, "."); nb = split(b, y, ".")
		n = (na > nb) ? na : nb
		for (i = 1; i <= n; i++) {
			if (x[i] + 0 < y[i] + 0) exit 0
			if (x[i] + 0 > y[i] + 0) exit 1
		}
		exit 1
	}'
}

is_number() {
	echo "$1" | grep -q -E '^[0-9]+(\.[0-9]+)*$'
}

# Refuse an image older than what is installed. The same number is allowed
# only with the same version string (reflash of the same release).
check_no_downgrade() {
	if [ "$FORCE" -eq 1 ]; then
		echo "Version check skipped (-F)"
		return 0
	fi
	if ! is_number "$RN"; then
		echo "No valid number= in MANIFEST (rebuild with mcxw_ota_pack.sh -R or -H)"
		return 1
	fi
	cur=$(sed -n 's/^number=//p' "$LAST_OK/MANIFEST" 2>/dev/null || true)
	cur_vs=$(sed -n 's/^version=//p' "$LAST_OK/MANIFEST" 2>/dev/null || true)
	if [ -z "$cur" ]; then
		echo "No installed release number in $LAST_OK/MANIFEST (first update):" \
			"application/host version not checked"
	elif ver_lt "$RN" "$cur"; then
		echo "Downgrade refused: image $RN ($VS) < installed $cur ($cur_vs)"
		return 1
	elif [ "$RN" = "$cur" ] && [ "$VS" != "$cur_vs" ]; then
		echo "Refused: number $RN already used by $cur_vs, image says $VS" \
			"(increment VERSION_TWEAK)"
		return 1
	else
		echo "Release number: installed $cur ($cur_vs), image $RN ($VS): OK"
	fi

	if [ -z "$NVS" ]; then
		echo "No nbu_version in MANIFEST: NBU version not checked"
		return 0
	fi
	cur_nbu=$(journalctl -u mcxw72-muxd --no-pager 2>/dev/null |
		sed -n 's/.*MCXW72 NBU version: \([0-9][0-9.]*\).*/\1/p' | tail -n 1)
	if [ -z "$cur_nbu" ]; then
		echo "Running NBU version unknown (no muxd log), use -F to force"
		return 1
	fi
	if ver_lt "$NVS" "$cur_nbu"; then
		echo "Downgrade refused: NBU image $NVS < running $cur_nbu"
		return 1
	fi
	echo "NBU version: running $cur_nbu, image $NVS: OK"
}

# Build host.tar and check both binaries report the MANIFEST version.
build_host() {
	[ -f "$X/host.tar" ] || { echo "No host.tar, host binaries unchanged"; return 0; }
	rm -rf "$BUILD"
	mkdir -p "$BUILD"
	tar xf "$X/host.tar" -C "$BUILD"
	make -C "$BUILD" || { echo "Host build failed"; return 1; }
	for b in muxd mcxw_isp; do
		v=$("$BUILD/$b" --version)
		if [ "$v" != "$VS" ]; then
			echo "$b version $v differs from MANIFEST $VS"
			return 1
		fi
	done
	echo "Host binaries built, version $VS"
}

install_host() {
	[ -f "$X/host.tar" ] || return 0
	for b in muxd mcxw_isp; do
		cp -p "$SBIN/$b" "$SBIN/${b}_backup"
		install -m 0755 "$BUILD/$b" "$SBIN/$b.new"
		mv "$SBIN/$b.new" "$SBIN/$b"
	done
	HOST_UPDATED=1
}

restore_host() {
	[ "${HOST_UPDATED:-0}" -eq 1 ] || return 0
	for b in muxd mcxw_isp; do
		if [ -f "$SBIN/${b}_backup" ]; then
			cp -p "$SBIN/${b}_backup" "$SBIN/$b"
		fi
	done
	echo "Host binaries restored from *_backup"
}

# Flash nbu.bin and zephyr.bin from directory $1.
flash() {
	"$SBIN/mcxw_isp" --uart "$UART" $ISP_ARGS
	$RB get-property 1
	echo "Programming NBU"
	$RB flash-erase-all 2
	$RB write-memory 0x48800000 "$1/nbu.bin"
	echo "Programming application"
	$RB flash-erase-all 0
	$RB write-memory 0x0 "$1/zephyr.bin"
	$RB reset
}

# Start the stack and check BLE and Thread are up.
check_stack() {
	since=$(date '+%Y-%m-%d %H:%M:%S')
	systemctl start mcxw72.target || true
	for u in mcxw72-muxd mcxw72-btattach mcxw72-otbr mcxw72-thread; do
		if ! systemctl is-active -q "$u"; then
			echo "$u not active"
			return 1
		fi
	done
	if ! journalctl -u mcxw72-muxd --since "$since" --no-pager | grep -q "matches"; then
		echo "muxd did not report a version match"
		return 1
	fi
	if ! hciconfig hci0 | grep -q "UP RUNNING"; then
		echo "hci0 not UP"
		return 1
	fi
	st=$($OT_CTL state 2>/dev/null | head -n 1 | tr -d '\r')
	case "$st" in
	leader | router | child) ;;
	*) echo "Thread state: ${st:-unknown}"; return 1 ;;
	esac
	echo "Stack OK: BLE hci0 UP, Thread $st"
}

rollback() {
	echo "Rolling back"
	systemctl stop mcxw72.target || true
	restore_host
	if [ -f "$LAST_OK/zephyr.bin" ] && [ -f "$LAST_OK/nbu.bin" ]; then
		echo "Reflashing MCXW72 from $LAST_OK"
		flash "$LAST_OK" || { echo "Rollback flash failed, retry with: $0 -g -f $LAST_OK/payload.tar"; return 1; }
	else
		echo "No $LAST_OK yet (first update): MCXW72 firmware not restored"
	fi
	check_stack || { echo "Stack still not OK after rollback"; return 1; }
}

if [ "$SKIP_DOWNLOAD" -eq 0 ]; then
	download || { echo "OTA download failed"; exit 1; }
	echo "OTA download succeeded: $PAYLOAD"
fi

check_payload || { echo "Invalid payload, nothing changed"; exit 1; }
check_no_downgrade || { echo "Version check failed, nothing changed"; exit 1; }
build_host || { echo "Host build check failed, nothing changed"; exit 1; }

systemctl stop mcxw72.target
sleep 1
install_host

if flash "$X" && check_stack; then
	rm -rf "$LAST_OK"
	mkdir -p "$LAST_OK"
	cp "$X/zephyr.bin" "$X/nbu.bin" "$X/MANIFEST" "$PAYLOAD" "$LAST_OK/"
	echo "MCXW72 OTA update to $VS succeeded"
	exit 0
fi

echo "MCXW72 OTA update to $VS failed"
rollback || true
exit 1
