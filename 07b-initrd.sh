#!/bin/bash
#
# This script converts a slackware initrd.img file to a salix
# initrd.img file. The slackware initrd should be created with
# 07a-slack-initrd.sh first, so that it includes the kernel modules for
# the kernel that we are going to use in the iso. If it's not there,
# it can be downloaded from a slackware repository, but then it's up to
# you to make sure that the kernel version matches.
#
# You really shouldn't build an initrd yourself if you're
# making a custom iso. Use the initrd files found in a
# Salix iso instead.
#
# No root privileges are needed, everything runs under fakeroot. Run
# it as a normal user.

if [ "$UID" -eq "0" ] && [ -z "$FAKEROOTKEY" ]; then
	echo "Don't run this script as root"
	exit 1
fi

# Everything needs to run in a single fakeroot session, so that file
# ownership and device nodes are kept until the initrd is repacked.
if [ -z "$FAKEROOTKEY" ]; then
	exec fakeroot -- "$0" "$@"
fi

CWD=`pwd`
SCRIPTSDIR=$CWD/initrd-scripts
TREE=$CWD/initrd/tree
# spkg needs real root privileges, so use installpkg instead
export PATH=/sbin:/usr/sbin:$PATH
export INSTLOCKDIR=$CWD/initrd/lock
mkdir -p $INSTLOCKDIR

if [ ! -f VERSION ]; then
	echo "No VERSION file."
	exit 1
else
	VER=`cat VERSION`
fi

if [ ! -f ARCH ]; then
	echo "No ARCH file."
	exit 1
else
	arch=`cat ARCH`
fi

unset LIBDIRSUFFIX
if [[ "$arch" == "x86_64" ]]; then
	export LIBDIRSUFFIX="64"
fi

SLACKREPO=http://download.salixos.org/$arch/slackware-$VER

mkdir -p initrd/$arch
rm -rf initrd/$arch/initrd.img

# get the slack initrd, if it's not created by 07a-slack-initrd.sh
if [ ! -f initrd/$arch/slack-initrd.img ]; then
	MSG="There is no initrd/$arch/slack-initrd.img file. You should\n\
create it with 07a-slack-initrd.sh, so that it has the kernel\n\
modules for the kernel that will be used in the iso.\n\
\n\
Do you want to download the slackware initrd from\n\
$SLACKREPO instead?"
	dialog --title "Download the Slackware initrd?" \
		--defaultno \
		--yesno "$MSG" 0 0
	if [ $? -ne 0 ]; then
		exit 0
	fi
	echo "Getting the slackware initrd..."
	wget $SLACKREPO/isolinux/initrd.img -O initrd/$arch/slack-initrd.img
	if [ $? -ne 0 ]; then
		echo "Download failed"
		rm -f initrd/$arch/slack-initrd.img
		exit 1
	fi
fi

# unpack slack initrd
echo "Unpacking slackware initrd..."
rm -rf $TREE
mkdir -p $TREE
cd $TREE
xzcat < $CWD/initrd/$arch/slack-initrd.img | cpio -i --quiet
cd $CWD

# The kernel modules in the initrd must match the kernel in the iso,
# otherwise no modules can be loaded at all
KMODVER=$(ls $TREE/lib/modules/ | head -n 1)
if [ -f kernel/$arch/generic.s/bzImage ]; then
	KVER=$(file -b kernel/$arch/generic.s/bzImage | \
		sed -n 's/.*version \([^ ]*\) .*/\1/p')
	if [ "$KMODVER" != "$KVER" ]; then
		echo "WARNING: The initrd has kernel modules for $KMODVER,"
		echo "WARNING: but the kernel in kernel/$arch/generic.s is $KVER."
		read -p "Press Enter to continue anyway or Ctrl-C to abort. "
	fi
fi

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

# download and install required packages
echo "Installing spkg..."
installpkg --terse -root $TREE iso/salix/core/spkg-*.t?z

# the slackware installer does not install the locale files for dialog
# and we need those to have the installer completely translated.
install_dialog () {
echo "Installing dialog..."
installpkg --terse -root $TREE iso/salix/core/dialog-*.t?z
}
install_dialog

# We just  need xzdec, needed by spkg. - Didier
install_xzdec () {
echo "Installing xzdec ..."
tar xf iso/salix/core/xz-*.t?z -C $TREE usr/bin/xzdec
mv $TREE/usr/bin/xzdec $TREE/bin/xzdec
}
install_xzdec

# pv is useful sometimes, especially when used with dd
install_pv () {
echo "Installing pv..."
tar xf iso/salix/core/pv-*.txz -C $TREE usr/bin/pv
mv $TREE/usr/bin/pv $TREE/bin/pv
}
install_pv

# We need gettext (but not gettext-tools) - Didier
install_gettext() {
echo "Installing gettext..."
tar xf iso/salix/core/gettext-[[:digit:]]*.txz -C $TREE --wildcards \
  usr/bin/{envsubst,gettext*}
}
install_gettext

# add some extra keymaps
add_keymaps () {
echo "Adding some extra keymaps..."
mkdir -p initrd/tmp
tar xf iso/salix/core/kbd-extra-*.txz \
  --wildcards \
  --strip-components=6 \
  -C initrd/tmp/ \
  usr/share/kbd/keymaps/i386/*/*.map.gz
for i in `ls initrd/tmp/*.map.gz`; do
  MAP=`echo $i | sed "s/\(.*\)\.map\.gz/\1/"`
  gunzip $i
  loadkeys -b $MAP.map > $MAP.bmap
  rm $MAP.map
done
mkdir -p initrd/keymaps
tar xf $TREE/etc/keymaps.tar.gz -C initrd/keymaps
mv initrd/tmp/*.bmap initrd/keymaps/
rmdir initrd/tmp
rm $TREE/etc/keymaps.tar.gz
cd initrd/keymaps
tar czf $TREE/etc/keymaps.tar.gz *.bmap
cd -
rm -rf initrd/keymaps
}
add_keymaps

# We need appropriate fonts for each locale - Didier
install_fonts() {
echo "Installing terminus fonts..."
FONT_LIST=$(grep -o "FONT[^=]*=[^;]*" $SCRIPTSDIR/etc-rc.d/rc.font | \
    sort | uniq | cut -d= -f2| sed ':a;N;s/\n/ /;ta')
for i in $FONT_LIST; do
  tar xf iso/salix/core/terminus-font-*t?z -C $TREE \
    usr/share/kbd/consolefonts/$i
done
}
install_fonts

# We need messages catalogs for available locales - Didier
install_messages_catalogs() {
echo "Installing messages catalogs"
for j in $(find po -name "*.po"); do
  LocaleDir=`echo $j | sed "s|po/\(.*\)\.po|\1|"`
  MO_DIR=$TREE/usr/share/locale/$LocaleDir/LC_MESSAGES
  mkdir -p $MO_DIR
  msgfmt --strict -c -v --statistics -o $MO_DIR/salix-installer.mo $j
  chown root:root $MO_DIR/salix-installer.mo
  chmod 644 $MO_DIR/salix-installer.mo
done
}
install_messages_catalogs

# We need definitions for all available locales. - Didier
install_locales_definitions() {
echo "Installing locale definitions"
mkdir -p $TREE/usr/lib$LIBDIRSUFFIX/locale
# glibc-i18n is big, so don't extract it in /tmp, which may be a tmpfs
I18NDIR=$(mktemp -d -p $CWD/initrd)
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
}
install_locales_definitions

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
# rm -rf $TREE/usr/share/locale
rm -rf $TREE/usr/src
rm -rf $TREE/var/lib/pkgtools
# remove cyrus-sasl stuff - No mre installed - Didier
# rm -f $TREE/usr/sbin/{pluginviewer,saslauthd,sasldblistusers2,saslpasswd2,testsaslauthd}
# rm -f $TREE/etc/rc.d/rc.saslauthd
# rm -rf $TREE/usr/lib${LIBDIRSUFFIX}/sasl*/

echo "Repacking initrd..."
# We didn't install modules, so no need for depmod
# depmod -b $TREE
rm -f $TREE/{wait-for-root,rootfs,rootdev,initrd-name}
(
  cd $TREE
  find . -print | cpio -o --owner root:root -H newc \
  | xz -9 -C crc32 > $CWD/initrd/$arch/initrd.img
)

# clean up
rm -rf $TREE $INSTLOCKDIR

echo "DONE!"

read -p 'Delete the Slackware initrd? Enter "y" to delete: ' DELETE
if [ x"$DELETE" == "xy" ]; then
	echo "Deleting slack-initrd.img."
	rm initrd/$arch/slack-initrd.img
fi
