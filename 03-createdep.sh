#!/bin/sh

export LANG=C
if [ ! -f ARCH ]; then
	echo "No ARCH file."
	exit 1
else
	export ARCH=`cat ARCH`
fi

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

if [ ! -f slapt/slapt-getrc.$ARCH ]; then
	echo "No slapt/slapt-getrc.$ARCH, run 01-downloadpackages.sh first."
	exit 1
fi

PKGDATA=`sed -n "s/^WORKINGDIR=//p" slapt/slapt-getrc.$ARCH`/package_data
if [ ! -f "$PKGDATA" ]; then
	echo "No $PKGDATA, run 01-downloadpackages.sh first."
	exit 1
fi

# Running slapt-get --show for every package is slow, because it loads all the
# package data every time. Read the dependencies directly from the package data
# instead. If a package is in more than one repository, the first one with the
# highest priority is used, like slapt-get does. The packages that are not in
# the package data are printed.
find ./iso/salix -type f -name '*.t[gx]z' -print | awk '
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
	{
		name = $0
		sub(/.*\//, "", name)
		if (!(name in deps)) {
			print
			next
		}
		dep = $0
		sub(/\.t[gx]z$/, ".dep", dep)
		printf "%s", deps[name] > dep
		close(dep)
	}' "$PKGDATA" - | while read pkg
do
	# This exact version is not in the repositories (any more), so use the
	# dependencies of the version that slapt-get finds.
	PKGNAME=`basename $pkg | sed "s/\(.*\)-\(.*\)-\(.*\)-\(.*\)\.t[gx]z/\1/"`
	echo "`basename $pkg` is not in the package data, asking slapt-get for $PKGNAME"
	DEPS=`/usr/sbin/slapt-get -c slapt/slapt-getrc.$ARCH --show $PKGNAME < /dev/null |grep "Package Required:   "|sed "s/Package Required:   //"`
	echo -n $DEPS > `echo $pkg | sed "s/\.t[gx]z/\.dep/"`
done
