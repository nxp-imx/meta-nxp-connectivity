#!/bin/sh
# SPDX-FileCopyrightText: Copyright 2026 NXP
# SPDX-License-Identifier: BSD-3-Clause
#
# Build a Matter OTA image (.ota) that carries the MCXW72 application and
# NBU binaries and, with -H, the host sources (muxd, mcxw_isp). The payload
# is a tar with zephyr.bin, nbu.bin, optionally host.tar, and a MANIFEST
# with the version and the MD5 of each file, compressed with -c (gzip by
# default) to reduce the number of BDX blocks. Run on the build PC (needs the
# connectedhomeip tree for ota_image_tool.py), then copy the .ota to the
# OTA provider i.MX93.
#
# The version string comes from the host VERSION file (make -s version) when
# -H is given, and must be present in zephyr.bin: host and firmware are
# strictly coupled, muxd refuses to start on a mismatch.

set -e

CHIP_ROOT=${CHIP_ROOT:-/home/nxf87843/redfinch/NXP_downstream/connectedhomeip}
VID=0xFFF1
PID=0x8001
VN=3
VS=
HOST_DIR=
NBU_VS=
RN=
OUT=mcxw72_fw.ota
COMP=gzip

usage() {
	echo "Usage: $0 -a zephyr.bin -n nbu.bin [-H host_files_dir] [-v vid] [-p pid]"
	echo "          [-V version_num] [-s version_str] [-R release_number]"
	echo "          [-N nbu_version] [-c gzip|xz|none] [-o out.ota]"
	echo "  -H  directory with Makefile, VERSION and src/ of muxd/mcxw_isp;"
	echo "      the version string is then read from VERSION"
	echo "  -s  version string; required without -H, must match VERSION with -H"
	echo "  -R  numeric release number MAJOR.MINOR.PATCH.TWEAK; required without"
	echo "      -H, must match VERSION with -H (make -s number)"
	echo "  -N  NBU version (for example 1.9.38), written to MANIFEST so the"
	echo "      requestor can refuse an NBU downgrade"
	echo "  -c  payload compression (default gzip); xz needs xz on the requestor"
	exit 1
}

die() {
	echo "$0: $*" >&2
	exit 1
}

while getopts ":a:n:H:v:p:V:s:R:N:c:o:" opt; do
	case $opt in
	R) RN=$OPTARG ;;
	N) NBU_VS=$OPTARG ;;
	a) APP=$OPTARG ;;
	n) NBU=$OPTARG ;;
	H) HOST_DIR=$OPTARG ;;
	v) VID=$OPTARG ;;
	p) PID=$OPTARG ;;
	V) VN=$OPTARG ;;
	s) VS=$OPTARG ;;
	c) COMP=$OPTARG ;;
	o) OUT=$OPTARG ;;
	*) usage ;;
	esac
done

[ -f "${APP:-}" ] && [ -f "${NBU:-}" ] || usage
case $COMP in
gzip | xz | none) ;;
*) die "unknown compression $COMP" ;;
esac

if [ -n "$HOST_DIR" ]; then
	for f in Makefile VERSION src; do
		[ -e "$HOST_DIR/$f" ] || die "missing $HOST_DIR/$f"
	done
	HV=$(make -s -C "$HOST_DIR" version)
	[ -n "$HV" ] || die "cannot read the version from $HOST_DIR/VERSION"
	if [ -n "$VS" ] && [ "$VS" != "$HV" ]; then
		die "-s $VS differs from host VERSION $HV"
	fi
	VS=$HV
	HN=$(make -s -C "$HOST_DIR" number)
	if [ -n "$RN" ] && [ "$RN" != "$HN" ]; then
		die "-R $RN differs from host VERSION $HN"
	fi
	RN=$HN
fi
[ -n "$VS" ] || die "no version: give -H or -s"
[ -n "$RN" ] || die "no release number: give -H or -R"
echo "$RN" | grep -q -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' ||
	die "release number '$RN' is not MAJOR.MINOR.PATCH.TWEAK"

# The firmware embeds its version string; refuse a mismatched image.
grep -q -a -F "$VS" "$APP" || die "version '$VS' not found in $APP"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cp "$APP" "$TMP/zephyr.bin"
cp "$NBU" "$TMP/nbu.bin"
FILES="nbu.bin zephyr.bin"

if [ -n "$HOST_DIR" ]; then
	tar cf "$TMP/host.tar" -C "$HOST_DIR" \
		--exclude='*.o' --exclude='muxd' --exclude='mcxw_isp' \
		Makefile VERSION src
	FILES="$FILES host.tar"
fi

(
	cd "$TMP"
	{
		echo "version=$VS"
		echo "number=$RN"
		if [ -n "$NBU_VS" ]; then
			echo "nbu_version=$NBU_VS"
		fi
		for f in $FILES; do
			echo "$f $(md5sum "$f" | cut -d' ' -f1)"
		done
	} > MANIFEST
	# shellcheck disable=SC2086
	tar cf payload.tar MANIFEST $FILES
	case $COMP in
	gzip) gzip -9 -n payload.tar && mv payload.tar.gz payload.tar ;;
	xz) xz -9 payload.tar && mv payload.tar.xz payload.tar ;;
	esac
)
echo "Payload: $(wc -c < "$TMP/payload.tar") bytes ($COMP)"

echo "MANIFEST:"
cat "$TMP/MANIFEST"

python3 "$CHIP_ROOT/src/app/ota_image_tool.py" create \
	-v "$VID" -p "$PID" -vn "$VN" -vs "$VS" -da sha256 \
	"$TMP/payload.tar" "$OUT"

python3 "$CHIP_ROOT/src/app/ota_image_tool.py" show "$OUT"
echo "Created $OUT"
