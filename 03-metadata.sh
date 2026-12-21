#!/bin/bash
#
# This script creates the files that describe the packages in iso/salix:
#
# - a .md5 and a .desc file next to every package
# - iso/CHECKSUMS.md5, the checksums of all packages
# - iso/PACKAGELIST, the sorted list of all packages
# - iso/PACKAGES.TXT.gz, which makes the ISO usable as a slapt-get
#   repository

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

set -e -o pipefail
export LANG=C

if [ ! -f ARCH ]; then
	echo "No ARCH file."
	exit 1
fi
arch=`cat ARCH`

RC=slapt/slapt-getrc.$arch
if [ ! -f $RC ]; then
	echo "No $RC, run 01-downloadpackages.sh first."
	exit 1
fi

PKGDATA=`sed -n "s/^WORKINGDIR=//p" $RC`/package_data
if [ ! -f "$PKGDATA" ]; then
	echo "No $PKGDATA, run 01-downloadpackages.sh first."
	exit 1
fi

if [ ! -d iso/salix ]; then
	echo "No iso/salix, run 02-arrangepackages.sh first."
	exit 1
fi

TMP=`mktemp -d`
trap 'rm -rf "$TMP"' EXIT

# The size and path of every package, relative to the root of the ISO
( cd iso && find ./salix -type f -name '*.t[gx]z' -printf '%s %p\n' ) > $TMP/pkgs
if [ ! -s $TMP/pkgs ]; then
	echo "No packages in iso/salix, run 02-arrangepackages.sh first."
	exit 1
fi

echo "Creating the checksums and the package list..."
( cd iso && cut -d ' ' -f 2 $TMP/pkgs | xargs md5sum ) > iso/CHECKSUMS.md5
awk '{
	md5file = "iso/" $2
	sub(/t[gx]z$/, "md5", md5file)
	name = $2
	sub(/.*\//, "", name)
	print $1 "  " name > md5file
	close(md5file)
}' iso/CHECKSUMS.md5
sed "s|.*/||" $TMP/pkgs | sort > iso/PACKAGELIST

echo "Finding the dependencies..."
# Running slapt-get --show for every package is slow, because it loads all the
# package data every time. Read the dependencies directly from the package data
# instead. If a package is in more than one repository, the first one with the
# highest priority is used, like slapt-get does.
touch $TMP/deps $TMP/missing
awk -v missing=$TMP/missing '
	FNR == NR {
		if (/^PACKAGE NAME:/) {
			name = $3
		} else if (/^PACKAGE PRIORITY:/) {
			use = !(name in prio) || $3 + 0 > prio[name]
			if (use) prio[name] = $3 + 0
		} else if (/^PACKAGE REQUIRED:/ && use) {
			sub(/^PACKAGE REQUIRED: */, "")
			sub(/ *$/, "")
			deps[name] = $0
		}
		next
	}
	$0 in deps { print $0 "\t" deps[$0]; next }
	{ print > missing }
' "$PKGDATA" iso/PACKAGELIST > $TMP/deps

# If the exact version of a package is not in the repositories (any more), use
# the dependencies of the version that slapt-get finds.
while read name; do
	pkgname=${name%-*-*-*}
	echo "$name is not in the package data, asking slapt-get for $pkgname"
	deps=`/usr/sbin/slapt-get -c $RC --show $pkgname < /dev/null | \
		sed -n "s/^Package Required: *//p"` || \
		echo "WARNING: No dependencies found for $name"
	printf '%s\t%s\n' "$name" "$deps" >> $TMP/deps
done < $TMP/missing

echo "Extracting the package descriptions..."
# slack-desc is almost always near the start of a package, so stop reading
# when it is found, instead of decompressing the whole package.
mkdir $TMP/slack-desc
while read size pkg; do
	name=${pkg##*/}
	tar xOf iso/$pkg --occurrence=1 install/slack-desc | \
		awk '/:/ && !/^#/' > $TMP/slack-desc/$name || \
		echo "WARNING: Can't read the description of $name"
done < $TMP/pkgs

echo "Creating PACKAGES.TXT.gz..."
awk -v tmp=$TMP '
	BEGIN { print "" }
	FNR == NR {
		i = index($0, "\t")
		deps[substr($0, 1, i - 1)] = substr($0, i + 1)
		next
	}
	{
		pkg = $2
		name = pkg
		sub(/.*\//, "", name)
		location = pkg
		sub(/\/[^\/]*$/, "", location)
		pkgname = name
		sub(/-[^-]*-[^-]*-[^-]*$/, "", pkgname)

		size = int($1 / 1024)
		# This is only an approximation, there is nothing as fast as
		# gunzip -l that works for all xz files
		usize = size * 4
		if (pkg ~ /tgz$/) {
			cmd = "gunzip -l iso/" pkg " | tail -n 1"
			cmd | getline line
			close(cmd)
			split(line, sizes)
			size = int(sizes[1] / 1024)
			usize = int(sizes[2] / 1024)
		}

		print "PACKAGE NAME:  " name
		if (ENVIRON["DL_URL"] != "")
			print "PACKAGE MIRROR:  " ENVIRON["DL_URL"]
		print "PACKAGE LOCATION:  " location
		print "PACKAGE SIZE (compressed):  " size " K"
		print "PACKAGE SIZE (uncompressed):  " usize " K"
		print "PACKAGE REQUIRED:  " deps[name]
		print "PACKAGE DESCRIPTION:"

		desc = "iso/" pkg
		sub(/t[gx]z$/, "desc", desc)
		printf "" > desc
		slackdesc = tmp "/slack-desc/" name
		while ((getline line < slackdesc) > 0) {
			print line
			if (index(line, pkgname ":") == 1)
				line = substr(line, length(pkgname) + 2)
			print line > desc
		}
		close(slackdesc)
		close(desc)
		print ""
	}
' $TMP/deps $TMP/pkgs | gzip -9 > iso/PACKAGES.TXT.gz

# This is not needed any more
rm -f lists

echo "DONE!"
