#!/bin/bash
#
# This script creates the files needed to boot the installation media
# on UEFI systems with GRUB:
#
# - efi/EFI/BOOT/bootx64.efi, a GRUB EFI image with an embedded config
#   that finds the iso by looking for the kernel and then loads
#   /EFI/BOOT/grub.cfg from it
# - efi/EFI/BOOT/{grub.cfg,osdetect.cfg,tools.cfg}, the GRUB menus
# - isolinux/x86_64/efiboot.img, the El Torito EFI boot image, a FAT
#   image that includes bootx64.efi
#
# The kernel and initrd are not copied in EFI/BOOT, the GRUB menu uses
# the ones in /kernels and /isolinux.
#
# GRUB (for grub-mkimage and the x86_64-efi modules), dosfstools and
# mtools need to be installed. No root privileges are needed.

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

set -e

if [ ! -f VERSION ]; then
	echo "No VERSION file."
	exit 1
fi
VER=`cat VERSION`

if [ ! -f ARCH ]; then
	echo "No ARCH file."
	exit 1
fi
arch=`cat ARCH`

if [[ "$arch" != "x86_64" ]]; then
	echo "This only works for x86_64."
	exit 1
fi

GRUBMODDIR=${GRUBMODDIR:-/usr/lib64/grub/x86_64-efi}
for i in grub-mkimage mkfs.fat mmd mcopy; do
	if ! PATH=/sbin:/usr/sbin:$PATH which $i > /dev/null 2>&1; then
		echo "$i is needed, but not found."
		exit 1
	fi
done
if [ ! -d $GRUBMODDIR ]; then
	echo "Can't find the GRUB x86_64-efi modules in $GRUBMODDIR"
	exit 1
fi

if [ ! -f kernel/$arch/generic.s/bzImage ]; then
	echo "I can't find the kernel in kernel/$arch/generic.s/bzImage"
	exit 1
fi

# osdetect.cfg and tools.cfg are taken from the Slackware tree, either a
# local one or from the mirror
SLACKREPO=${SLACKREPO:-/mnt/repos/$arch/slackware-$VER}
MIRROR=https://download.salixos.org/$arch/slackware-$VER

rm -rf efi
mkdir -p efi/EFI/BOOT isolinux/$arch

# The embedded config finds the iso by looking for a file that only
# exists there. This needs to match what is actually in the iso!
cat << EOF > efi/grub-embedded.cfg
search --file --set=root /kernels/generic.s/bzImage
set prefix=(\$root)/EFI/BOOT/
EOF

echo "Creating bootx64.efi..."
grub-mkimage --directory=$GRUBMODDIR \
	--format=x86_64-efi \
	--output=efi/EFI/BOOT/bootx64.efi \
	--config=efi/grub-embedded.cfg \
	--compression=xz \
	--prefix=/EFI/BOOT \
	part_gpt part_msdos fat f2fs ext2 hfs hfsplus iso9660 udf ufs1 ufs2 \
	zfs chain linux boot appleldr configfile normal regexp minicmd reboot \
	halt search search_fs_file search_fs_uuid search_label gfxterm gfxmenu \
	efi_gop efi_uga all_video loadbios gzio echo true probe loadenv \
	bitmap_scale font cat help ls png jpeg tga test at_keyboard \
	usb_keyboard zstd
rm efi/grub-embedded.cfg

# The GRUB menus
cp efi-files/grub/grub.cfg efi/EFI/BOOT/
for f in osdetect.cfg tools.cfg; do
	if [ -f $SLACKREPO/EFI/BOOT/$f ]; then
		cp $SLACKREPO/EFI/BOOT/$f efi/EFI/BOOT/
	else
		wget -q $MIRROR/EFI/BOOT/$f -O efi/EFI/BOOT/$f
	fi
done

# Create the efiboot.img file, a FAT12 image with bootx64.efi in
# /EFI/BOOT. Files are copied in with mtools, so that we don't need to
# mount it.
echo "Creating efiboot.img..."
rm -f isolinux/$arch/efiboot.img
# Make it large enough for bootx64.efi, with some room to spare
SIZE=$(( $(stat -c %s efi/EFI/BOOT/bootx64.efi) / 1024 + 512 ))
[ $SIZE -lt 1440 ] && SIZE=1440
/sbin/mkfs.fat -F 12 -n SALIXEFI -C isolinux/$arch/efiboot.img $SIZE > /dev/null
mmd -i isolinux/$arch/efiboot.img ::/EFI ::/EFI/BOOT
mcopy -i isolinux/$arch/efiboot.img efi/EFI/BOOT/bootx64.efi ::/EFI/BOOT/

echo "DONE!"
set +e
