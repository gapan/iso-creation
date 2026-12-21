#!/bin/bash

export LANG=en_US

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

# slapt-get keeps its GPG keyring in /etc/slapt-get, which only root can
# write to. Run it in a user namespace with a private keyring mounted over
# /etc/slapt-get, and with a private cache in WORKINGDIR, so no root
# access is needed.
if ! unshare -rm true 2> /dev/null; then
	echo "ERROR: unshare -rm does not work, user namespaces are needed"
	exit 1
fi
CWD=`pwd`
SLAPTDIR=$CWD/slapt
slapt() {
	unshare -rm sh -c \
		'mount --bind "$0" /etc/slapt-get && exec /usr/sbin/slapt-get "$@"' \
		"$SLAPTDIR/gnupg" "$@"
}

EDITIONS="Xfce KDE MATE Ratpoison Openbox Fluxbox LXDE Core None"

usage() {
	echo "Usage: $0 [VERSION EDITION ARCH]"
	echo "EDITION is one of: $EDITIONS"
	echo "ARCH is i486 or x86_64"
	echo "Without arguments, the values are asked for interactively."
}

if [ $# -eq 3 ]; then
	VER=$1
	EDITIONNAME=""
	for e in $EDITIONS; do
		if [ "${e,,}" = "${2,,}" ]; then
			EDITIONNAME=$e
		fi
	done
	if [ -z "$EDITIONNAME" ]; then
		echo "Unknown edition: $2"
		usage
		exit 1
	fi
	arch=$3
	case "$arch" in
		i486|x86_64) ;;
		*)
			echo "Unknown arch: $arch"
			usage
			exit 1
			;;
	esac
elif [ $# -ne 0 ]; then
	usage
	exit 1
else
	answer="$(eval dialog \
		--title \"Enter Salix version\" \
		--stdout \
		--inputbox \
		\"Enter the salix version you want to create the iso for:\" \
		0 0 )"
	retval=$?
	if [ $retval -eq 1 ] || [ $retval -eq 255 ]; then
		exit 0
	fi
	VER=$answer

	answer="$(eval dialog \
		--stdout \
		--title \"Select edition\" \
		--menu \"Select the edition you want to download packages for:\" \
		0 0 0 \
		$(for e in $EDITIONS; do echo -n "'$e' 'o' "; done) )"
	retval=$?
	if [ $retval -eq 1 ] || [ $retval -eq 255 ]; then
		exit 0
	fi
	EDITIONNAME=$answer

	answer="$(eval dialog --title \"Select arch\" \
		--stdout \
		--menu \"Select the target architecture:\" \
		0 0 0 \
		'i486' 'o' \
		'x86_64' 'o')"
	retval=$?
	if [ $retval -eq 1 ] || [ $retval -eq 255 ]; then
		exit 0
	fi
	arch=$answer
fi

rm -f lists
echo "$VER" > VERSION
echo "$EDITIONNAME" > EDITION
echo "$arch" > ARCH
edition=`echo $EDITIONNAME | tr '[:upper:]' '[:lower:]'`
ln -sf lists-$edition lists

mkdir -p $SLAPTDIR/cache $SLAPTDIR/gnupg
chmod 700 $SLAPTDIR/gnupg
RC=$SLAPTDIR/slapt-getrc.$arch
sed "s|^WORKINGDIR=.*|WORKINGDIR=$SLAPTDIR/cache|" slapt-getrc.$arch > $RC

if ! slapt --add-keys -c $RC; then
	echo "ERROR: Can't import the keys of the repositories"
	exit 1
fi
# Importing the keys starts a gpg-agent, stop it
unshare -rm sh -c \
	'mount --bind "$0" /etc/slapt-get && gpgconf --homedir /etc/slapt-get --kill gpg-agent' \
	"$SLAPTDIR/gnupg"
if ! slapt -u -c $RC; then
	echo "ERROR: Can't update the package data"
	exit 1
fi
slapt --clean -c $RC
rm -f $SLAPTDIR/failed
{
	AAAPKG=`cat lists/AAA`
	KERNELPKG=`cat lists/KERNEL`
	if [ $arch == "x86_64" ]; then
		COREPKG=`cat lists/CORE lists/EFI`
	else
		COREPKG=`cat lists/CORE`
	fi
	if [ -f lists/BASIC ]; then
		BASICPKG=`cat lists/BASIC`
	else
		BASICPKG=""
	fi
	if [ -f lists/FULL ]; then
		FULLPKG=`cat lists/FULL`
	else
		FULLPKG=""
	fi
	if [[ "$arch" == "x86_64" ]]; then
		if [ -f lists/EFI ]; then
			EFIPKG=`cat lists/EFI`
		fi
		if [ -f lists/EFI-GUI ]; then
			EFIGUIPKG=`cat lists/EFI-GUI`
		fi
	fi
	SETTINGSPKG=`cat lists/SETTINGS`
	for i in $AAAPKG $KERNELPKG $COREPKG $BASICPKG $FULLPKG $EFIPKG \
		$EFIGUIPKG $SETTINGSPKG; do
		slapt -d --no-dep --reinstall -c $RC -i $i 2>&1 | \
			tee $SLAPTDIR/last.log
		# Packages that are not in the repositories are just skipped,
		# anything else is an error
		if [ ${PIPESTATUS[0]} -ne 0 ] && \
			! grep -q "^No such package" $SLAPTDIR/last.log; then
			echo $i >> $SLAPTDIR/failed
		fi
	done
} 2>&1 | tee download-$arch.log
rm -f $SLAPTDIR/last.log

grep "connect to server" download-$arch.log
grep "No such" download-$arch.log
grep "Write failed" download-$arch.log
grep "Failed" download-$arch.log

if [ -f $SLAPTDIR/failed ]; then
	echo "ERROR: These packages could not be downloaded:"
	cat $SLAPTDIR/failed
	exit 1
fi

exit 0
