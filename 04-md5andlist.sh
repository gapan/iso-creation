#!/bin/sh

if [ "$UID" -eq "0" ]; then
	echo "Don't run this script as root"
	exit 1
fi

rm -f iso/CHECKSUMS.md5 iso/PACKAGELIST

# Create the .md5 files that don't exist yet, with a single md5sum run
find ./iso/salix -type f -name '*.t[gx]z' -print | while read pkg
do
	[ -f ${pkg%t[gx]z}md5 ] || echo $pkg
done | xargs -r md5sum | awk '{
	md5file = $2
	sub(/t[gx]z$/, "md5", md5file)
	name = $2
	sub(/.*\//, "", name)
	print $1 "  " name > md5file
	close(md5file)
}'

# Put them all together, with paths relative to the iso directory
find ./iso/salix -type f -name '*.t[gx]z' -print | awk '{
	md5file = $0
	sub(/t[gx]z$/, "md5", md5file)
	if ((getline line < md5file) <= 0) {
		print "Cannot read " md5file > "/dev/stderr"
		exit 1
	}
	close(md5file)
	split(line, md5)
	sub(/^\.\/iso\//, "./")
	print md5[1] "  " $0
}' > iso/CHECKSUMS.md5 || exit 1

find ./iso/salix -type f -name '*.t[gx]z' -print | sed "s|.*/||" | sort > iso/PACKAGELIST
