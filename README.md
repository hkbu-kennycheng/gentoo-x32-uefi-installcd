# Gentoo x32 Standalone UEFI Executable (`gentoo-x32-uefi-installcd`)

Builds self-contained Gentoo Linux **x32 ABI** (`x86_64` ILP32) standalone UEFI executables from the [`gentoo-x32-docker`](https://github.com/hkbu-kennycheng/gentoo-x32-docker) container images, configured inside QEMU, booted with [`edera-dev/sprout`](https://github.com/edera-dev/sprout), and pre-configured with [`gentoo-x32-overlay`](https://github.com/hkbu-kennycheng/gentoo-x32-overlay).

## Variants

| Variant | Base Container Image | Output EFI Executable | Output Sprout ESP Image |
| --- | --- | --- | --- |
| `minimal` | `kennycheng/gentoo-stage3:x32-systemd` | `gentoo-x32-minimal.efi` | `gentoo-x32-minimal-esp.img` |
| `desktop` | `kennycheng/gentoo-stage4:x32-systemd` | `gentoo-x32-desktop.efi` | `gentoo-x32-desktop-esp.img` |

## What's Inside

- **64-bit Linux Kernel (`CONFIG_X86_X32_ABI=y`, `CONFIG_EFI_STUB=y`)** packed with an `xz`-compressed `image.squashfs` rootfs into a Unified Kernel Image (UKI) via `ukify`, mounting an `overlayfs` live root at boot.
- **Pre-configured `gentoo-x32-overlay`** at `/var/db/repos/gentoo-x32-overlay` with `/etc/portage/repos.conf/gentoo-x32-overlay.conf` and `/etc/portage/patches` symlinked.
- **Edera Sprout UEFI Bootloader** (`sprout.efi` at `\EFI\BOOT\BOOTX64.EFI` with `\sprout.toml`) in the generated FAT32 ESP image, plus `/usr/lib/sprout/sprout.efi` inside the live rootfs.
- **Live System Defaults**: `systemd` init, automatic root login on `tty1` and `ttyS0` (password `gentoo`), and DHCP via `systemd-networkd` / `systemd-resolved`.

## Installation & Usage

### 1. Download from GitHub Releases

Download the latest release assets from [Releases](https://github.com/hkbu-kennycheng/gentoo-x32-uefi-installcd/releases) (or via `gh`):

```bash
gh release download -R hkbu-kennycheng/gentoo-x32-uefi-installcd --pattern 'gentoo-x32-minimal*'
```

### 2. Boot in QEMU (OVMF)

You can boot the ready-made Sprout FAT32 ESP image directly in QEMU:

```bash
qemu-system-x86_64 \
  -machine q35 -enable-kvm -cpu host -m 4096 -smp 4 \
  -bios /usr/share/ovmf/OVMF.fd \
  -device virtio-rng-pci \
  -drive format=raw,if=virtio,file=gentoo-x32-minimal-esp.img \
  -nographic -serial mon:stdio
```

For the `desktop` image, increase memory to `-m 6144` (and omit `-nographic` if you want graphical output).

### 3. Install to a USB Drive or EFI System Partition (ESP)

**Option A — Flash the prebuilt ESP image to a USB drive:**

```bash
# Replace /dev/sdX with your USB block device
sudo dd if=gentoo-x32-minimal-esp.img of=/dev/sdX bs=4M status=progress conv=fsync
```

**Option B — Standalone removable-media path (no separate bootloader needed):**

Because `gentoo-x32-<variant>.efi` is a self-contained UEFI executable, it can be placed directly at the UEFI removable-media fallback path `EFI/Boot/bootx64.efi` (64-bit x86_64 UEFI, which x32 uses; 32-bit IA32 UEFI systems use `EFI/Boot/bootia32.efi`):

```bash
sudo mkdir -p /boot/efi/EFI/Boot
sudo cp gentoo-x32-minimal.efi /boot/efi/EFI/Boot/bootx64.efi
```

**Option C — With Edera Sprout bootloader on an existing ESP (`/boot/efi`):**

```bash
sudo mkdir -p /boot/efi/EFI/Boot /boot/efi/EFI/Linux
sudo cp sprout.efi /boot/efi/EFI/Boot/bootx64.efi
sudo cp sprout-minimal.toml /boot/efi/sprout.toml
sudo cp gentoo-x32-minimal.efi /boot/efi/EFI/Linux/gentoo-x32-minimal.efi
```

Optionally register a UEFI firmware boot entry:

```bash
sudo efibootmgr -d /dev/sdX -p 1 -C -L 'Gentoo x32 (Sprout)' -l '\EFI\BOOT\BOOTX64.EFI'
```

### 4. Using `gentoo-x32-overlay` & `sprout` Inside the Live Environment

Once booted into the live Gentoo x32 shell:

```bash
# Verify x32 ABI userland
file /bin/bash

# Sync Gentoo main tree (minimal/desktop) and gentoo-x32-overlay
emerge-webrsync
emerge --sync gentoo-x32-overlay

# Sprout UEFI binary is also pre-installed for target disk setup
ls -lh /usr/lib/sprout/sprout.efi
```

## Local Build & QEMU Test

Requirements on Ubuntu/Debian: `docker`, `qemu-system-x86`, `ovmf`, `e2fsprogs`, `squashfs-tools`, `busybox-static`, `systemd-boot-efi`, `systemd-ukify`, `dosfstools`, `mtools`, `build-essential`, `bc`, `bison`, `flex`, `libelf-dev`, `libssl-dev`.

```bash
# Export container rootfs, configure inside QEMU, and build UKI + Sprout ESP image
sudo ./scripts/build-qemu.sh minimal
sudo ./scripts/build-qemu.sh desktop

# Boot and test in QEMU
./scripts/test-qemu.sh minimal
./scripts/test-qemu.sh desktop
```
