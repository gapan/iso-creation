#!/bin/sh

export LANG=C

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

# Get the descriptions of the packages that don't have a .txt file yet.
# slack-desc is almost always near the start of a package, so stop reading
# when it is found, instead of decompressing the whole package.
find ./iso/salix -type f -name '*.t[glx]z' -print | while read pkg
do
	TXT=${pkg%t[glx]z}txt
	[ -f $TXT ] || tar xOf $pkg --occurrence=1 install/slack-desc | \
		awk '/:/ && !/^#/' > $TXT
done

# Write a .meta and a .desc file for every package
find ./iso/salix -type f -name '*.t[glx]z' -printf '%s %p\n' | awk '{
	bytes = $1
	pkg = $2
	base = pkg
	sub(/t[glx]z$/, "", base)
	name = pkg
	sub(/.*\//, "", name)
	location = pkg
	sub(/\/[^\/]*$/, "", location)
	# The location has to be relative to the root of the ISO
	sub(/^\.\/iso\//, "./", location)
	pkgname = name
	# Skip anything that is not named like a package
	if (!sub(/-[^-]*-[^-]*-[^-]*$/, "", pkgname)) next

	size = int(bytes / 1024)
	# This is only an approximation, there is nothing as fast as gunzip -l
	# that works for all xz and lzma files
	usize = size * 4
	if (pkg ~ /tgz$/) {
		cmd = "gunzip -l " pkg " | tail -n 1"
		cmd | getline line
		close(cmd)
		split(line, sizes)
		size = int(sizes[1] / 1024)
		usize = int(sizes[2] / 1024)
	}

	required = ""
	getline required < (base "dep")
	close(base "dep")

	meta = base "meta"
	desc = base "desc"
	print "PACKAGE NAME:  " name > meta
	if (ENVIRON["DL_URL"] != "")
		print "PACKAGE MIRROR:  " ENVIRON["DL_URL"] > meta
	print "PACKAGE LOCATION:  " location > meta
	print "PACKAGE SIZE (compressed):  " size " K" > meta
	print "PACKAGE SIZE (uncompressed):  " usize " K" > meta
	print "PACKAGE REQUIRED:  " required > meta
	print "PACKAGE DESCRIPTION:" > meta
	printf "" > desc
	while ((getline line < (base "txt")) > 0) {
		if (line ~ /:/ && line !~ /^#/) print line > meta
		if (index(line, pkgname ":") == 1)
			line = substr(line, length(pkgname) + 2)
		print line > desc
	}
	close(base "txt")
	print "" > meta
	close(meta)
	close(desc)
}'

{
	echo ''
	find ./iso/salix -type f -name '*.meta' -exec cat {} +
} | gzip -9 -c - > iso/PACKAGES.TXT.gz
