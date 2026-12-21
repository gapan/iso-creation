#!/bin/bash
#
# This script builds the Salix installer initrd from scratch, in
# initrd/$arch/initrd.img.
#
# First the Slackware installer is built from the Slackware $VER package
# tree (including the official patches) and the kernel-generic package
# of our choice, with the build_installer.sh script from the Slackware
# installer sources (in slack-installer/) and the busybox, dropbear,
# nano, bricktick and dnsmasq sources that come with it.
# build_installer.sh is kept as it is upstream; the Salix changes to it
# are in build_installer.sh.salix.patch, which is applied to a copy of
# it.
#
# Then the Salix installer scripts (initrd-scripts/), translations and
# a few packages from iso/salix/core are added to it, so
# 02-arrangepackages.sh must have run before this.
#
# The kernel that the initrd was built for is copied to
# kernel/$arch/generic.s, to be used for the iso as well.
#
# No root privileges are needed, everything runs in a single fakeroot
# session. Run it as a normal user.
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
#   KEEPWORK      set to 1 to keep WORK when done (default: remove it)

set -e
# Needed to find package names in the Slackware tree:
shopt -s extglob

if [ "$UID" -eq "0" ] && [ -z "$FAKEROOTKEY" ]; then
	echo "Don't run this script as root"
	exit 1
fi

if [ -z "$FAKEROOTKEY" ]; then
	for i in fakeroot unshare xz cpio depmod patch msgfmt loadkeys; do
		if ! PATH=/sbin:/usr/sbin:$PATH which $i > /dev/null 2>&1; then
			echo "$i is needed, but not found."
			exit 1
		fi
	done
	if ! unshare -r true 2> /dev/null; then
		echo "Unprivileged user namespaces are needed (for ldconfig)."
		exit 1
	fi
	# Everything needs to run in a single fakeroot session, so that file
	# ownership and device nodes are kept until the initrd is packed.
	exec fakeroot -- "$0" "$@"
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
LIBDIRSUFFIX="64"

CWD=`pwd`
SCRIPTSDIR=$CWD/initrd-scripts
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
LOG=$CWD/initrd/build-$arch.log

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
# The Salix packages that are added to the initrd
for i in spkg dialog xz pv gettext kbd-extra terminus-font glibc-i18n; do
	if ! ls iso/salix/core/$i-+([^-])-+([^-])-+([^-]).t?z > /dev/null 2>&1; then
		echo "Can't find the $i package in iso/salix/core."
		echo "Run 01-downloadpackages.sh and 02-arrangepackages.sh first."
		exit 1
	fi
done

echo "Slackware tree: $SLACKREPO"
echo "Kernel package: $KERNELPKG"
echo "Sources:        $INSTALLERSRC"

rm -rf $WORK initrd/$arch/initrd.img
mkdir -p $SLACKROOT/$SLACKDIR $SLACKROOT/kernels/generic.s initrd/$arch

#
# Build the Slackware installer
#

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
export PATH=/sbin:/usr/sbin:$PATH
export INSTLOCKDIR=$WORK/lock
echo "Building the Slackware installer (see $LOG)..."
(
	cd $WORK
	env \
		TMP=$WORK/tmp/build \
		SLACKROOT=$SLACKROOT \
		KERNELMODPKG="$SLACKROOT/$SLACKDIR/a/kernel-generic-*.t?z" \
		KERNELFW_PKG="$SLACKROOT/$SLACKDIR/a/kernel-firmware-*.t?z" \
		INSTALLERVERSION=$VER \
		NUMJOBS="-j$(nproc)" \
		NOPACK=1 \
		bash $WORK/build_installer.sh -nu < /dev/null
) > $LOG 2>&1 || {
	echo "Build failed, see $LOG"
	exit 1
}
grep '^\*\*\* ' $LOG || true

TREE=$WORK/tmp/build/package-slackware-installer/$arch-installer-filesystem
if [ ! -d $TREE/lib/modules ]; then
	echo "The installer tree wasn't created, see $LOG"
	exit 1
fi

#
# Turn it into the Salix installer
#

# replace rc.d scripts
echo "Replacing rc.d scripts..."
rm $TREE/etc/rc.d/*
cp $SCRIPTSDIR/etc-rc.d/* $TREE/etc/rc.d/
# rc.S doesn't create /etc/mtab any more, use the kernel's mount table
ln -sf /proc/mounts $TREE/etc/mtab
# replace setup scripts
echo "Replacing setup scripts..."
rm $TREE/usr/lib/setup/*
cp $SCRIPTSDIR/usr-lib-setup/* $TREE/usr/lib/setup/

# spkg needs real root privileges, so use installpkg instead
echo "Installing spkg..."
installpkg --terse -root $TREE iso/salix/core/spkg-*.t?z

# the slackware installer does not install the locale files for dialog
# and we need those to have the installer completely translated.
echo "Installing dialog..."
installpkg --terse -root $TREE iso/salix/core/dialog-*.t?z

# We just  need xzdec, needed by spkg. - Didier
echo "Installing xzdec ..."
tar xf iso/salix/core/xz-*.t?z -C $TREE usr/bin/xzdec
mv $TREE/usr/bin/xzdec $TREE/bin/xzdec

# pv is useful sometimes, especially when used with dd
echo "Installing pv..."
tar xf iso/salix/core/pv-*.txz -C $TREE usr/bin/pv
mv $TREE/usr/bin/pv $TREE/bin/pv

# We need gettext (but not gettext-tools) - Didier
echo "Installing gettext..."
tar xf iso/salix/core/gettext-[[:digit:]]*.txz -C $TREE --wildcards \
	usr/bin/{envsubst,gettext*}

# add some extra keymaps
echo "Adding some extra keymaps..."
KEYMAPS=$WORK/keymaps
mkdir -p $KEYMAPS/new
tar xf iso/salix/core/kbd-extra-*.txz \
	--wildcards \
	--strip-components=6 \
	-C $KEYMAPS/new \
	usr/share/kbd/keymaps/i386/*/*.map.gz
for i in $KEYMAPS/new/*.map.gz; do
	MAP=${i%.map.gz}
	gunzip $i
	loadkeys -b $MAP.map > $MAP.bmap
	rm $MAP.map
done
tar xf $TREE/etc/keymaps.tar.gz -C $KEYMAPS
mv $KEYMAPS/new/*.bmap $KEYMAPS/
rm $TREE/etc/keymaps.tar.gz
( cd $KEYMAPS && tar czf $TREE/etc/keymaps.tar.gz *.bmap )
rm -rf $KEYMAPS

# We need appropriate fonts for each locale - Didier
echo "Installing terminus fonts..."
FONT_LIST=$(grep -o "FONT[^=]*=[^;]*" $SCRIPTSDIR/etc-rc.d/rc.font | \
	sort | uniq | cut -d= -f2| sed ':a;N;s/\n/ /;ta')
for i in $FONT_LIST; do
	tar xf iso/salix/core/terminus-font-*t?z -C $TREE \
		usr/share/kbd/consolefonts/$i
done

# We need messages catalogs for available locales - Didier
echo "Installing messages catalogs..."
for j in $(find po -name "*.po"); do
	LocaleDir=`echo $j | sed "s|po/\(.*\)\.po|\1|"`
	MO_DIR=$TREE/usr/share/locale/$LocaleDir/LC_MESSAGES
	mkdir -p $MO_DIR
	msgfmt --strict -c -o $MO_DIR/salix-installer.mo $j
	chown root:root $MO_DIR/salix-installer.mo
	chmod 644 $MO_DIR/salix-installer.mo
done

# We need definitions for all available locales. - Didier
echo "Installing locale definitions..."
mkdir -p $TREE/usr/lib$LIBDIRSUFFIX/locale
I18NDIR=$WORK/i18n
mkdir -p $I18NDIR
# We can't cherry pick the locales we need from the archive, because it
# contains hard links. - Didier
tar -xf iso/salix/core/glibc-i18n-*.txz -C $I18NDIR
# Read the available locales from the isolinux boot menu options. Use
# the 64-bit one, it shouldn't make a difference anyway. Downside is
# that if there is no menu option for a locale, there is no support for
# it during installation.
LOCALES=$( grep LANG isolinux-files/x86_64/isolinux.cfg | \
	sed "s/.* LANG=\(.*\)\.utf8/\1.utf8/" | tr '\n' ' ' )
for i in $LOCALES; do
	cp -a $I18NDIR/usr/lib$LIBDIRSUFFIX/locale/$i \
		$TREE/usr/lib$LIBDIRSUFFIX/locale
done
rm -rf $I18NDIR

echo "Tweaking config files..."
# network logon message
cat << EOF > $TREE/etc/motd.net

Welcome to Salix${LIBDIRSUFFIX} $VER

Please run '. /etc/profile' to initialise the environment.

EOF
# change the hostname
sed "s/slackware/salix${LIBDIRSUFFIX}/g" -i $TREE/etc/HOSTNAME
sed "/^127.0.0.1/s|slackware|salix${LIBDIRSUFFIX}|g" -i $TREE/etc/hosts

# add "setup" to bash history so it can be recalled with up arrow
echo "setup" > $TREE/.bash_history

# remove not needed dirs
echo "Removing unnecessary stuff..."
rm -rf $TREE/usr/{doc,include,man,src}
# For localization, we need $TREE/usr/share/locale!
rm -rf $TREE/var/lib/pkgtools
rm -f $TREE/{wait-for-root,rootfs,rootdev,initrd-name}

# fakeroot keeps the faked file types and modes in a database indexed by
# inode. If a file it knows about is removed or replaced by a process
# outside fakeroot (like ldconfig in build_installer.sh), the record
# stays, and a new file that gets the same inode is shown with the old
# file's type and mode. Make sure that didn't happen: apart from device
# nodes, which only exist in fakeroot, the types and modes fakeroot shows
# must be the real ones. fakeroot keeps the owner's write permission on
# real files (and all owner permissions on real directories), so those
# are not compared.
echo "Checking the file types and modes..."
( cd $TREE && find . -printf '%p\t%y\t%m\n' ) > $WORK/faked.list
( cd $TREE && env -u LD_PRELOAD find . -printf '%p\t%y\t%m\n' ) > $WORK/real.list
if ! awk -F '\t' '
	function oct(s,  n, i) {
		n = 0
		for (i = 1; i <= length(s); i++)
			n = n * 8 + substr(s, i, 1)
		return n
	}
	# The mode without the owner bits that fakeroot may change
	function cmpmode(type, mode) {
		mode = oct(mode)
		if (type == "d")
			return mode - int(mode / 64) % 8 * 64
		return mode - int(mode / 128) % 2 * 128
	}
	NR == FNR { rtype[$1] = $2; rmode[$1] = $3; next }
	$2 == "c" || $2 == "b" { next }
	$2 != rtype[$1] || cmpmode($2, $3) != cmpmode($2, rmode[$1]) {
		print "  " $1 ": fakeroot shows " $2 " " $3 ", really " \
			rtype[$1] " " rmode[$1]
		bad = 1
	}
	END { exit bad }' $WORK/real.list $WORK/faked.list; then
	echo "fakeroot shows wrong file types or modes for the files above."
	exit 1
fi

echo "Packing the initrd..."
(
	set -o pipefail
	cd $TREE
	find . -print | cpio -o --quiet --owner root:root -H newc \
	| xz -9 -C crc32 > $CWD/initrd/$arch/initrd.img
)

# The kernel the initrd was built for, to be used for the iso as well:
rm -rf $CWD/kernel/$arch/generic.s
mkdir -p $CWD/kernel/$arch/generic.s
cp $SLACKROOT/kernels/generic.s/{bzImage,System.map.gz,config} \
	$CWD/kernel/$arch/generic.s/

if [ "$KEEPWORK" = "1" ]; then
	echo "Kept $WORK"
else
	rm -rf $WORK
fi

echo "Created initrd/$arch/initrd.img"
echo "Copied the kernel to kernel/$arch/generic.s"
echo "DONE!"
