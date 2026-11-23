#!/bin/sh
# SPDX-FileCopyrightText: Copyright 2026 NXP
# SPDX-License-Identifier: BSD-3-Clause
#
# Matter OTA provider side, run on the provider i.MX93.
#
# 1. Start chip-ota-provider-app with the MCXW72 .ota image.
# 2. Commission the provider and the requestor with chip-tool (on network).
# 3. Write the provider ACL so that the requestor may query it.
# 4. Announce the provider to the requestor: the requestor then queries the
#    provider and downloads the image.
#
# Start mcxw_ota.sh on the requestor i.MX93 first: it must be in
# commissioning mode when this script pairs it.

set -e

OTA_FILE=/root/mcxw72_fw.ota
PROVIDER_NODE=0xDEADBEEF
PROVIDER_DISC=22
PROVIDER_PORT=5565
REQUESTOR_NODE=0x1234567890
REQUESTOR_DISC=18
PASSCODE=20202021
LOG=/tmp/chip-ota-provider.log

usage() {
	echo "Usage: $0 [-f file.ota] [-d requestor_discriminator] [-p passcode]"
	exit 1
}

while getopts ":f:d:p:" opt; do
	case $opt in
	f) OTA_FILE=$OPTARG ;;
	d) REQUESTOR_DISC=$OPTARG ;;
	p) PASSCODE=$OPTARG ;;
	*) usage ;;
	esac
done

[ -f "$OTA_FILE" ] || { echo "OTA file not found: $OTA_FILE"; exit 1; }

# Fresh provider state for each run.
pkill -f chip-ota-provider-app 2>/dev/null || true
rm -rf /tmp/chip_kvs_provider

echo "Step 1: start chip-ota-provider-app ($OTA_FILE), log in $LOG"
chip-ota-provider-app --discriminator "$PROVIDER_DISC" \
	--secured-device-port "$PROVIDER_PORT" \
	--KVS /tmp/chip_kvs_provider --filepath "$OTA_FILE" -P 10 > "$LOG" 2>&1 &
sleep 3

echo "Step 2: commission the provider ($PROVIDER_NODE) and the requestor ($REQUESTOR_NODE)"
chip-tool pairing onnetwork-long "$PROVIDER_NODE" "$PASSCODE" "$PROVIDER_DISC"
chip-tool pairing onnetwork-long "$REQUESTOR_NODE" "$PASSCODE" "$REQUESTOR_DISC"

echo "Step 3: provider ACL (admin for chip-tool, operate for any node of the fabric)"
chip-tool accesscontrol write acl \
	'[{"fabricIndex": 1, "privilege": 5, "authMode": 2, "subjects": [112233], "targets": null}, {"fabricIndex": 1, "privilege": 3, "authMode": 2, "subjects": null, "targets": null}]' \
	"$PROVIDER_NODE" 0

echo "Step 4: announce the provider to the requestor"
chip-tool otasoftwareupdaterequestor announce-otaprovider \
	"$PROVIDER_NODE" 0 0 0 "$REQUESTOR_NODE" 0

echo "Done. Follow the transfer with: tail -f $LOG"
echo "The requestor prints \"OTA image downloaded to\" then programs the MCXW72."
