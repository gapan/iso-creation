# Salix ISO creation

The scripts in this directory create the Salix installation ISO images. They
are numbered and are run in that order, from this directory, as a normal user:
none of them needs root.

The result is a hybrid ISO that boots on BIOS machines (isolinux) and on UEFI
machines (GRUB), from a DVD or a USB stick. It contains the Salix installer and
the packages of one edition (Xfce, MATE, ...). The installer always installs
GRUB as the boot loader.

## Quick start

```sh
./01-downloadpackages.sh 15.0 xfce x86_64
./02-arrangepackages.sh
./03-metadata.sh
./07-initrd.sh
./08-isolinux.sh
./09-kernel.sh
./10-efi-grub.sh
./20-gatherfiles.sh
./99-createiso.sh 15.0
```

or all of them in one go, stopping if one of them fails:

```sh
./build.sh 15.0 xfce
```

This creates `salix64-xfce-15.0.iso` and `salix64-xfce-15.0.pkglist` (the
package list, for Distrowatch) in this directory. A full Xfce build takes
about 20 minutes.

`01-downloadpackages.sh` and `99-createiso.sh` can also be run without
arguments, and then ask for the values in dialog boxes. 99 asks for the
version that goes into the ISO name and volume ID. It offers the one in the
`VERSION` file as the default, and a suffix like `beta1` or `RC1` can be
added there.

## Requirements

The scripts are meant to run on Salix (or Slackware) 15.0 x86_64. Apart from
what a full installation has, they need:

- slapt-get and gnupg, to download the packages;
- unprivileged user namespaces (`unshare -r` must work), for slapt-get and
  ldconfig;
- fakeroot, to build the initrd;
- xz, cpio, kmod (depmod), patch, gettext-tools (msgfmt) and kbd
  (loadkeys), also for the initrd;
- GRUB with its x86_64-efi modules, dosfstools and mtools, for UEFI booting;
- syslinux and libisoburn (xorriso), for the ISO itself;
- dialog, if 01 and 99 are run without arguments.

The packages are taken from the repositories in `slapt-getrc.$arch`. That file
expects local mirrors in `/mnt/repos/$arch/`, for:

- Slackware 15.0 and Slackware extra (`slackware-15.0`, `extra-15.0`);
- Salix (`15.0`);
- the newer Xfce (`xfce4.20-15.0`);
- the newer kernel (`kernel6.18-15.0`).

Edit the `SOURCE` lines to use other mirrors. The Slackware tree, including
`isolinux/` and `patches/`, is also used directly by 07 and 10.

Disk space: the downloaded packages, the `iso` tree and the ISO need about 2
GB each for Xfce. 07 needs about 2 GB more while it runs (see `WORK` below).

## The scripts

### build.sh VERSION EDITION [ISOVERSION]

Runs all the scripts below in order, except for 11, and stops at the first one
that fails. After fixing the problem, the build can be continued by running
the rest of the scripts by hand.

ISOVERSION is the version for 99, for example `15.0beta1`. The default is
VERSION. Only x86_64 ISOs can be built, because 07 doesn't support i486.

### 01-downloadpackages.sh VERSION EDITION ARCH

Writes the `VERSION`, `EDITION` and `ARCH` files that all the other scripts
read. It also points the `lists` symlink to the edition's package lists, and
downloads all the packages in them.

- EDITION is one of Xfce, KDE, MATE, Ratpoison, Openbox, Fluxbox, LXDE, Core
  or None, in any case.
- ARCH is x86_64 or i486.

slapt-get normally needs root, both for its cache in `/var/slapt-get` and for
its GPG keyring, which is always `/etc/slapt-get`. 01 works around that:

- it writes a copy of `slapt-getrc.$arch` to `slapt/`, with the cache in
  `slapt/cache`;
- it runs slapt-get in a user namespace with a private keyring in
  `slapt/gnupg` mounted over `/etc/slapt-get`;
- it imports the repository keys into that keyring, so signatures are still
  checked.

At the end it shows the packages that couldn't be found. They are skipped, but
if any other package can't be downloaded it exits with an error. The full log
is in `download-$arch.log`.

### 02-arrangepackages.sh

Creates the `iso/salix/` package tree. Each package from the cache goes into
the directory of the list it is in: `aaa`, `kernels`, `core`, `efi`, `basic`,
`efi-gui`, `full` or `settings`.

### 03-metadata.sh

Creates the files that describe the packages in `iso/salix/`:

- a `.md5` and a `.desc` file next to every package;
- `iso/CHECKSUMS.md5` and `iso/PACKAGELIST`;
- `iso/PACKAGES.TXT.gz`, so that the ISO can be used as a slapt-get repository
  (see `README.iso`). The dependencies in it come from the slapt-get package
  data.

It also removes the `lists` symlink.

### 07-initrd.sh

Builds the installer initrd from scratch, in `initrd/$arch/initrd.img`:

1. It creates a Slackware 15.0 package tree, with the packages from
   `patches/` and the kernel-generic package of our choice.
2. It builds the Slackware installer from it with Slackware's
   `build_installer.sh` (see `slack-installer/` below).
3. It turns that into the Salix installer. It replaces the rc.d and setup
   scripts with the ones in `initrd-scripts/`, and compiles the translations
   in `po/`. It adds spkg, dialog, keymaps, console fonts and the locale
   definitions from the packages in `iso/salix/core`, so 02 must have run
   first.
4. It packs the initrd once, and copies the kernel it was built for to
   `kernel/$arch/generic.s`, to be used in the ISO as well.

By default the kernel is the latest kernel-generic package in the repository
whose `SOURCE` line in `slapt-getrc.$arch` has "kernel" in its path. That way
it is the same kernel that 01 downloads and the installer installs.

Everything runs in a single fakeroot session. Before packing, the script
checks that the file types and permissions fakeroot shows are the real ones.
The build log is in `initrd/build-$arch.log`. These variables can be set to
change the defaults:

| Variable       | Default                                                  |
|----------------|----------------------------------------------------------|
| `SLACKREPO`    | `/mnt/repos/$arch/slackware-$VER`                        |
| `KERNELPKG`    | the latest kernel-generic in the kernel repository, or else in `../kernel` |
| `INSTALLERSRC` | `slack-installer/sources`                                |
| `WORK`         | `initrd/build-$arch`, the build directory (about 2 GB)   |
| `KEEPWORK`     | unset; set it to 1 to keep `WORK` when done              |

Only x86_64 is supported for now.

### 08-isolinux.sh

Puts together the BIOS boot files in `isolinux/$arch`:

- `isolinux.bin` from syslinux;
- the initrd;
- the menus from `isolinux-files/$arch`, with the edition name filled in.

### 09-kernel.sh

Makes sure there is a kernel in `kernel/$arch/generic.s`. 07 always puts the
right one there, so this normally does nothing. Without it, the kernel would
be downloaded from the Salix mirror, and then it would have to match the
modules in the initrd.

### 10-efi-grub.sh

Creates the UEFI boot files, without root:

- `efi/EFI/BOOT/bootx64.efi`, a GRUB EFI image;
- the GRUB menus, from `efi-files/grub` and the Slackware tree;
- `efi/efiboot.img`, the El Torito EFI boot image, labelled
  `SALIXEFI`.

The installer ignores a partition with that label when it looks for EFI
system partitions, so the USB stick it boots from isn't offered as one. x86_64
only. Set `GRUBMODDIR` if the GRUB modules aren't in
`/usr/lib64/grub/x86_64-efi`.

### 11-secureboot.sh

Not used: Salix ISOs don't support Secure Boot. It still needs root, and
it doesn't work as it is.

### 20-gatherfiles.sh

Copies the boot files, the kernel, the EFI files and `README.iso` into the
`iso` tree. For the None edition it empties the package directories.

### 99-createiso.sh VERSION

Creates the hybrid ISO with xorriso, and the `.pkglist` file next to it.

## Directories and files

- **`lists-*`:** the package lists of each edition. Each file is one
  directory of the package tree; the others link to `lists-core` for the
  shared ones.

  | File       | Installed                                         |
  |------------|---------------------------------------------------|
  | `AAA`      | first                                             |
  | `KERNEL`   | always                                            |
  | `CORE`     | always                                            |
  | `EFI`      | on UEFI systems                                   |
  | `BASIC`    | in basic and full installations                   |
  | `EFI-GUI`  | in basic and full installations on UEFI systems   |
  | `FULL`     | in full installations                             |
  | `SETTINGS` | last                                              |

  The Core edition has no `BASIC` or `FULL`. A package that isn't in the
  repositories for an architecture is just skipped, so the lists can be
  shared between architectures.
- **`slapt-getrc.x86_64`, `slapt-getrc.i486`:** the repositories to download
  from.
- **`initrd-scripts/`:** the Salix installer: the rc.d scripts
  (`etc-rc.d/`) and the setup scripts (`usr-lib-setup/`) that replace the
  Slackware ones in the initrd.
- **`po/`:** the installer translations.
- **`slack-installer/`:** what 07 uses to build the Slackware installer:
  - `build_installer.sh` and `module-blacklist`, from the Slackware current
    installer sources;
  - `build_installer.sh.salix.patch`, our changes to that script;
  - `sources/`, the busybox, dropbear, nano, bricktick and dnsmasq sources it
    builds.
- **`isolinux-files/`:** the isolinux menus and help screens.
- **`efi-files/grub/`:** the GRUB menu for UEFI booting.
- **`README.iso`:** the README file on the ISO.

All the other files and directories are created by the scripts and are
ignored by git:

- `VERSION`, `EDITION`, `ARCH`, `lists`;
- `slapt/`, `temp/`, `iso/`, `initrd/`, `isolinux/`, `kernel/`, `efi/`;
- the logs, the ISO and the package list.

## Common tasks

### Rebuilding after changing the installer

After changing `initrd-scripts/` or `po/`, there's no need to download the
packages again. As long as the `iso` tree from the last build is still there,
run:

```sh
./07-initrd.sh && ./08-isolinux.sh && ./20-gatherfiles.sh && ./99-createiso.sh 15.0
```

### Changing the kernel

Put the new kernel-generic package in the kernel repository, or set
`KERNELPKG`, and build from 01. The kernel in the initrd and the one installed
must be the same version, otherwise the installed system won't find its
modules.

### Updating build_installer.sh from Slackware

Slackware keeps `build_installer.sh` up to date in its installer sources.
Keep the file here identical to Slackware's, and our changes in
`build_installer.sh.salix.patch`:

1. Replace `slack-installer/build_installer.sh` (and `module-blacklist`) with
   the new ones.
2. Check that the patch still applies:

   ```sh
   patch --dry-run -o /dev/null slack-installer/build_installer.sh \
       < slack-installer/build_installer.sh.salix.patch
   ```

   07 stops with an error if it doesn't.
3. If it doesn't apply, apply it to a copy of the new script, fix what
   failed, and recreate the patch. Keep the description at its top:

   ```sh
   diff -u --label a/build_installer.sh --label b/build_installer.sh \
       slack-installer/build_installer.sh fixed-build_installer.sh
   ```

The Salix setup scripts in `initrd-scripts/` are maintained separately. They
are simpler than Slackware's and translated, so changes in the Slackware
installer have to be ported to them by hand.

### Testing the ISO

The ISO can be tested in QEMU, on BIOS:

```sh
qemu-img create -f qcow2 disk.qcow2 20G
qemu-system-x86_64 -enable-kvm -m 2048 -cdrom salix64-xfce-15.0.iso \
    -drive file=disk.qcow2,if=virtio
```

and on UEFI, with the OVMF firmware:

```sh
cp /usr/share/qemu/edk2-i386-vars.fd vars.fd
qemu-system-x86_64 -enable-kvm -m 2048 -machine q35 \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/qemu/edk2-x86_64-code.fd \
    -drive if=pflash,format=raw,file=vars.fd \
    -cdrom salix64-xfce-15.0.iso -drive file=disk.qcow2,if=virtio
```

On UEFI, create an EFI system partition when partitioning: the installer
needs one to install GRUB.
