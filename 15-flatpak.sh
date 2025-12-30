#!/bin/bash
# This only runs for 64bit systems, where flatpak is available.
# You need to make sure that the flatpaks listed in the FLATPAK file in
# the lists directory are already installed in the host machine.
# 
# flatpak collection for flathub needs to be configured:
# sudo flatpak remote-modify --collection-id=org.flathub.Stable flathub

if [ "$UID" -ne "0" ]; then
	echo "You need to be root to run this"
	exit 1
fi

if [ ! -f ARCH ]; then
	echo "No ARCH file."
	exit 1
fi

arch=`cat ARCH`
if [[ "$arch" != "x86_64" ]]; then
	echo "This only works for x86_64."
	exit 1
fi

rm -rf flatpak/flatpak-repo
mkdir -p flatpak/flatpak-repo
if [ -f lists/FLATPAK ]; then
	for i in `cat lists/FLATPAK`; do
		flatpak create-usb flatpak/flatpak-repo $i
	done
fi

cd flatpak
export BROTLI_QUALITY=0
slkbuild -X
