#!/bin/sh
#
# This script extracts the kernel image files+friends from the kernel
# packages that have been previously downloaded and places them inside
# the kernels directory

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

set -e

if [ ! -f ARCH ]; then
	echo "No ARCH file."
	exit 1
else
	arch=`cat ARCH`
fi

if [ ! -f VERSION ]; then
	echo "No VERSION file."
	exit 1
else
	VER=`cat VERSION`
fi

REPO=https://download.salixos.org/$arch/slackware-$VER/kernels

# 07a-slack-initrd.sh puts the kernel that the initrd was built for in
# kernel/$arch/generic.s. Keep that one, the kernel modules in the
# initrd must match it exactly.
if [ -f kernel/$arch/generic.s/bzImage ]; then
	echo "Using the existing kernel in kernel/$arch/generic.s:"
	file -b kernel/$arch/generic.s/bzImage
	echo "DONE!"
	exit 0
fi

rm -rf kernel/$arch

get_kernel() {
	KERNEL=$1
	mkdir -p kernel/$arch/$KERNEL
	cd kernel/$arch/$KERNEL
	wget --no-verbose $REPO/$KERNEL/bzImage
	wget --no-verbose $REPO/$KERNEL/System.map.gz
	wget --no-verbose $REPO/$KERNEL/config
	cd ../../..
}

# get the slack kernel
echo "Getting the slackware kernel..."
get_kernel generic.s

echo "DONE!"
set +e
