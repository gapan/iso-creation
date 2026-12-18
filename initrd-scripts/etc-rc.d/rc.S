#!/bin/sh
# rc.S:  Basic system initialization.

# Mount /proc:
/sbin/mount -v proc /proc -t proc 1> /dev/null

# Mount sysfs next:
/sbin/mount -v sysfs /sys -t sysfs 1> /dev/null

# The efivarfs filesystem is used for reading and writing EFI variables, such
# as the boot menu entries. By default efivarfs will be mounted read-write on
# the /sys/firmware/efi/efivars directory.
if [ -d /sys/firmware/efi/efivars ]; then
  mount -o rw -t efivarfs none /sys/firmware/efi/efivars
fi

# Set a root password for the Slackware Installer if set as a Kernel cmdline:
# This is intended for network installations where otherwise the root password
# would be unset.
# Note: this does not configure the OS root password.
# Passwords should be set as follows within the Kernel cmdline:
#   instrootpw=yourpassword
if grep -qoP 'instrootpw=\K\S+' /proc/cmdline ; then
  /bin/echo "root:$( grep -oP 'instrootpw=\K\S+' /proc/cmdline )" | /bin/busybox chpasswd
fi

# Activate swap:
/sbin/swapon -a 1> /dev/null

if [ -x /sbin/ldconfig ]; then
  /sbin/ldconfig 1> /dev/null
fi

## Detect serial console from kernel command line:
#if cat /proc/cmdline | grep console=ttyS 1> /dev/null 2> /dev/null ; then
#  SERIAL_CONSOLE="true"
#fi

# System logger (mostly to eat annoying messages):
/sbin/syslogd 2> /dev/null
sleep 1
/sbin/klogd -c 3 1> /dev/null

# Try to load the loop module:
modprobe loop 1> /dev/null 2> /dev/null

# Run udev:
/bin/bash /etc/rc.d/rc.udev start

# junk?
## Re-assemble RAID volumes:
#/sbin/mdadm -E -s > /etc/mdadm.conf
#/sbin/mdadm -S -s
#/sbin/mdadm -A -s
## This seems to make the kernel see partitions more reliably:
#fdisk -l /dev/md* 1> /dev/null 2> /dev/null

# Set up some swap on a ZRAM device:
ZRAMSIZE=$(echo $(cat /proc/meminfo | grep ^MemTotal:) | cut -f 2 -d ' ')
ZRAMCOMPRESSION=zstd
ZRAMPRIORITY=100
if [ ! -d /sys/devices/virtual/block/zram0 ]; then
  modprobe zram
fi
# In case of a 32-bit kernel, we are limited to 4G maximum ZRAM device size.
# If the RAM size is greater than 4G, then use 4G for the ZRAMSIZE.
if [ "$(uname -m)" = "i686" ]; then
  if [ "$ZRAMSIZE" -gt "4194304" ]; then
    ZRAMSIZE=4194304
  fi
fi
ZRAM_DEVICE=$(/sbin/zramctl -f -a $ZRAMCOMPRESSION -s ${ZRAMSIZE}K)
if [ ! -z $ZRAM_DEVICE ]; then
  /sbin/mkswap $ZRAM_DEVICE
  /sbin/swapon -p $ZRAMPRIORITY $ZRAM_DEVICE
fi
unset ZRAMCOMPRESSION ZRAM_DEVICE ZRAMPRIORITY ZRAMSIZE

# Here's the situation. Because of the practice of keeping the local
# time (rather than UTC) in the system's clock, at any given time half
# of the people doing an install will be creating files that upon
# reboot will appear to have been created in the future.
#
# There are a lot of things that aren't happy when that happens. The
# one that screams the most loudly is e2fsck, and we don't want to
# anger that! Sometimes it even proceeds to check the partitions just
# to be sure the user is fully punished.
#
# But, there's a simple solution. If we set the (temporary) Linux clock
# to yesterday (-24h), then there's no way that could occur. Everything
# on the system will be in the past (but not too far in the past).
# Since files will quickly be put into use and given the correct after
# reboot, this really shouldn't have a negative impact. Plus, it affects
# only newly created files during installation -- any file shipped in a
# package will have an accurate time of creation. (for its timezone ;-)
#
# Update: We have to use 2 days ago, or chroot()+timezone offset might
# still be in the future... <sigh>
#
touch /.today
/bin/sh /sbin/fakedate

if [ -x /etc/rc.d/rc.inet1 ]; then
  /bin/sh /etc/rc.d/rc.inet1
fi

# pcmciautils is installing rc.pcmcia as chmod 644, so we'll change that.
# It won't be run at boot time, but it'll make it easy for the pcmcia script
# or to run it from the command line.
chmod 755 /etc/rc.d/rc.pcmcia

# Scan for existing LVM partitions:
# We will run 'vgscan -ay' in the setup to prevent a 10 second sleep;
vgscan --mknodes 2> /tmp/foo
cat /tmp/foo | uniq
rm -f /tmp/foo

# Activate LVM volumes:
echo "Activating LVM volumes:"
vgchange -ay

# Load a properly-sized screen font:
if [ -x /etc/rc.d/rc.font ]; then
  /etc/rc.d/rc.font
fi

# Don't automatically blank the screen, or it will go black during the install
# process when stray keystrokes might be dangerous:
/bin/setterm -blank 0

# Load keyboard map from command line
for ARG in `cat /proc/cmdline` ; do
  if [ "`echo $ARG | cut -f1 -d=`" = "kbd" ]; then
    BMAP="`echo $ARG | cut -f2 -d=`.bmap"
    tar xzOf /etc/keymaps.tar.gz $BMAP | loadkmap
    unset BMAP
  else
    /bin/sh /etc/rc.d/rc.keymap
  fi 
done

# If possible, figure out what kernel we just booted with:
unset SLACK_KERNEL
for ARG in `cat /proc/cmdline` ; do
  if [ "`echo $ARG | cut -f 1 -d =`" = "SLACK_KERNEL" ]; then
    IMAGE="`echo $ARG | cut -f 2 -d =`"
    SLACK_KERNEL=$IMAGE
  fi 
done
export SLACK_KERNEL

. /etc/profile

# Provision for unattended network configuration:
/usr/lib/setup/SeTnet boot
# Start dropbear ssh server (only if a configured interface is present):
/etc/rc.d/rc.dropbear start

clear

# Inform the user, let them start the installation
echo "Welcome to the Salix installation!"
echo ""
echo "You may type \"setup\" to start the installation (or you can just"
echo "press the up arrow)."
echo ""
echo "You may also use this installation medium as a rescue system."
echo "You may open additional virtual terminals by using Ctrl-Alt-F1 to F3."
echo "You may see kernel related messages by using Ctrl-Alt-F4."
echo ""
