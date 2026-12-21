#!/bin/bash
#
# This script runs all the scripts that are needed to create an ISO, in
# order, and stops at the first one that fails.

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
	echo "Usage: $0 VERSION EDITION [ISOVERSION]"
	echo "For example: $0 15.0 xfce 15.0beta1"
	echo "ISOVERSION is used in the name of the ISO, the default is VERSION."
	exit 1
fi

VER=$1
EDITION=$2
ISOVER=${3:-$VER}

cd "$(dirname "$0")" || exit 1

run() {
	echo
	echo "=== $*"
	if ! ./"$@"; then
		echo
		echo "ERROR: $1 failed, stopping."
		exit 1
	fi
}

# 07-initrd.sh only supports x86_64
run 01-downloadpackages.sh "$VER" "$EDITION" x86_64
run 02-arrangepackages.sh
run 03-metadata.sh
run 07-initrd.sh
run 08-isolinux.sh
run 09-kernel.sh
run 10-efi-grub.sh
run 20-gatherfiles.sh
run 99-createiso.sh "$ISOVER"

echo
echo "All done in $((SECONDS / 60)) minutes."
