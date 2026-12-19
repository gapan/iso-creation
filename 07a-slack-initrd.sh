#!/bin/bash
#
# This script builds a Slackware installer initrd from scratch, using
# the Slackware $VER package tree (including the official patches) and
# the kernel-generic package of our choice. The result is placed in
# initrd/$arch/slack-initrd.img, which is then turned into the salix
# initrd by 07b-initrd.sh.
#
# It uses the build_installer.sh script from the Slackware installer
# sources (in slack-installer/), and the busybox, dropbear, nano,
# bricktick and dnsmasq sources that come with it. build_installer.sh is
# kept as it is upstream; the Salix changes to it are in
# build_installer.sh.salix.patch, which is applied to a copy of it.
#
# No root privileges are needed, everything runs under fakeroot.
#
# The following variables can be set to override the defaults:
#   SLACKREPO     the Slackware package tree to use
#                 (default: /mnt/repos/$arch/slackware-$VER)
#   KERNELPKG     the kernel-generic package to use
#                 (default: the latest one in the kernel repository of
#                 slapt-getrc.$arch, or else in ../kernel)
#   INSTALLERSRC  the directory with the busybox, dropbear etc. sources
#                 (default: slack-installer/sources)
#   WORK          the directory to build in, needs about 2GB of space
#                 (default: initrd/build-$arch)

set -e
# Needed to find package names in the Slackware tree:
shopt -s extglob

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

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
	echo "Only x86_64 is supported for now."
	exit 1
fi
SLACKDIR=slackware64

for i in fakeroot unshare xz cpio depmod patch; do
	if ! PATH=/sbin:/usr/sbin:$PATH which $i > /dev/null 2>&1; then
		echo "$i is needed, but not found."
		exit 1
	fi
done
if ! unshare -r true 2> /dev/null; then
	echo "Unprivileged user namespaces are needed (for ldconfig)."
	exit 1
fi

CWD=`pwd`
SLACKREPO=${SLACKREPO:-/mnt/repos/$arch/slackware-$VER}
# Use the kernel from the kernel repository in slapt-getrc, so that the
# installer kernel is the same as the one that 01-downloadpackages.sh gets.
# Fall back to a package in ../kernel.
KERNELREPO=$(sed -n 's|^SOURCE=file://\([^:]*kernel[^:]*\):.*|\1|p' $CWD/slapt-getrc.$arch 2> /dev/null | tail -n 1)
if [ -z "$KERNELPKG" ] && [ -n "$KERNELREPO" ]; then
	KERNELPKG=$(find $KERNELREPO -name "kernel-generic-*-$arch-*.t?z" 2> /dev/null | sort -V | tail -n 1)
fi
KERNELPKG=${KERNELPKG:-$(ls -1 $CWD/../kernel/kernel-generic-*-$arch-*.t?z 2> /dev/null | tail -n 1)}
INSTALLERSRC=${INSTALLERSRC:-$CWD/slack-installer/sources}
WORK=${WORK:-$CWD/initrd/build-$arch}
SLACKROOT=$WORK/slackroot

if [ ! -d $SLACKREPO/$SLACKDIR ]; then
	echo "Can't find the Slackware package tree in $SLACKREPO"
	exit 1
fi
if [ -z "$KERNELPKG" ] || [ ! -f "$KERNELPKG" ]; then
	echo "Can't find the kernel-generic package. Set KERNELPKG."
	exit 1
fi
KERNELPKG=$(readlink -f $KERNELPKG)
for i in busybox dropbear nano bricktick dnsmasq; do
	if [ ! -d $INSTALLERSRC/$i ]; then
		echo "Can't find the $i sources in $INSTALLERSRC/$i"
		exit 1
	fi
done
INSTALLERSRC=$(readlink -f $INSTALLERSRC)

echo "Slackware tree: $SLACKREPO"
echo "Kernel package: $KERNELPKG"
echo "Sources:        $INSTALLERSRC"

rm -rf $WORK
mkdir -p $SLACKROOT/$SLACKDIR $SLACKROOT/kernels/generic.s

# Create a Slackware tree with symlinks to the original packages...
echo "Creating the Slackware package tree..."
pkgname() {
	basename $1 | rev | cut -d- -f4- | rev
}
for series in $SLACKREPO/$SLACKDIR/*/; do
	s=$(basename $series)
	mkdir -p $SLACKROOT/$SLACKDIR/$s
	for p in $series/*.t?z; do
		[ -e "$p" ] || continue
		ln -s $p $SLACKROOT/$SLACKDIR/$s/
	done
done

# ...replacing them with the updated ones in patches/ where available...
if [ -d $SLACKREPO/patches/packages ]; then
	for p in $SLACKREPO/patches/packages/*.t?z; do
		[ -e "$p" ] || continue
		n=$(pkgname $p)
		for old in $SLACKROOT/$SLACKDIR/*/$n-+([^-])-+([^-])-+([^-]).t?z; do
			[ -L "$old" ] || continue
			ln -sf $p $(dirname $old)/
			[ "$(basename $old)" != "$(basename $p)" ] && rm $old
		done
	done
fi

# ...and using our own kernel. The modules are inside kernel-generic,
# there is no separate kernel-modules package any more.
rm -f $SLACKROOT/$SLACKDIR/a/kernel-{generic,huge,modules}-*.t?z
ln -s $KERNELPKG $SLACKROOT/$SLACKDIR/a/

# The kernel image and System.map are expected in kernels/generic.s
mkdir -p $WORK/kernel
tar xf $KERNELPKG -C $WORK/kernel --wildcards 'boot/vmlinuz-*' 'boot/System.map-*' 'boot/config-*'
cp $WORK/kernel/boot/vmlinuz-* $SLACKROOT/kernels/generic.s/bzImage
gzip -9c $WORK/kernel/boot/System.map-* > $SLACKROOT/kernels/generic.s/System.map.gz
cp $WORK/kernel/boot/config-* $SLACKROOT/kernels/generic.s/config
rm -rf $WORK/kernel

# The initrd skeleton (directory layout, config files and scripts) is
# taken from the Slackware $VER initrd. The salix scripts replace the
# Slackware ones later anyway.
ln -s $SLACKREPO/isolinux $SLACKROOT/isolinux

# build_installer.sh looks for its sources in ./sources first. We don't
# use the initrd skeleton tarball in there, it is for Slackware current.
mkdir -p $WORK/sources
for i in busybox dropbear nano bricktick dnsmasq; do
	ln -s $INSTALLERSRC/$i $WORK/sources/$i
done

# Apply the Salix changes to a copy of build_installer.sh. It looks for
# module-blacklist next to itself.
if ! patch -s --no-backup-if-mismatch -o $WORK/build_installer.sh \
	$CWD/slack-installer/build_installer.sh \
	< $CWD/slack-installer/build_installer.sh.salix.patch; then
	echo "build_installer.sh.salix.patch doesn't apply any more, update it."
	exit 1
fi
ln -s $CWD/slack-installer/module-blacklist $WORK/module-blacklist

mkdir -p $WORK/tmp $WORK/lock
echo "Building the installer initrd (see $WORK/build.log)..."
(
	cd $WORK
	fakeroot -- env \
		PATH=/sbin:/usr/sbin:$PATH \
		TMP=$WORK/tmp/build \
		INSTLOCKDIR=$WORK/lock \
		SLACKROOT=$SLACKROOT \
		KERNELMODPKG="$SLACKROOT/$SLACKDIR/a/kernel-generic-*.t?z" \
		KERNELFW_PKG="$SLACKROOT/$SLACKDIR/a/kernel-firmware-*.t?z" \
		INSTALLERVERSION=$VER \
		NUMJOBS="-j$(nproc)" \
		bash $WORK/build_installer.sh -nu < /dev/null
) > $WORK/build.log 2>&1 || {
	echo "Build failed, see $WORK/build.log"
	exit 1
}

if [ ! -f $WORK/initrd.img ]; then
	echo "No initrd.img was created, see $WORK/build.log"
	exit 1
fi

mkdir -p $CWD/initrd/$arch
mv $WORK/initrd.img $CWD/initrd/$arch/slack-initrd.img
# The kernel the initrd was built for, to be used for the iso as well:
rm -rf $CWD/kernel/$arch/generic.s
mkdir -p $CWD/kernel/$arch/generic.s
cp $SLACKROOT/kernels/generic.s/{bzImage,System.map.gz,config} \
	$CWD/kernel/$arch/generic.s/

grep '^\*\*\* ' $WORK/build.log || true
echo "Created initrd/$arch/slack-initrd.img"
echo "Copied the kernel to kernel/$arch/generic.s"
echo "You can remove $WORK now, or keep it to look at the build log."
echo "DONE!"
