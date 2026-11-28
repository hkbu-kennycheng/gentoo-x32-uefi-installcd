# Gentoo x32 Standalone UEFI Executable (`gentoo-x32-uefi-installcd`)

Builds self-contained Gentoo Linux **x32 ABI** (`x86_64` ILP32) standalone UEFI executables from the [`gentoo-x32-docker`](https://github.com/hkbu-kennycheng/gentoo-x32-docker) container images, booted with [`edera-dev/sprout`](https://github.com/edera-dev/sprout) and pre-configured with [`gentoo-x32-overlay`](https://github.com/hkbu-kennycheng/gentoo-x32-overlay).

## Variants

| Variant | Base Container Image | Output EFI Executable | Output Sprout ESP Image |
| --- | --- | --- | --- |
| `minimal` | `kennycheng/gentoo-stage3:x32-systemd` | `gentoo-x32-minimal.efi` | `gentoo-x32-minimal-esp.img` |
| `desktop` | `kennycheng/gentoo-stage4:x32-systemd` | `gentoo-x32-desktop.efi` | `gentoo-x32-desktop-esp.img` |

## What's Inside

- **64-bit Linux Kernel (`CONFIG_X86_X32_ABI=y`, `CONFIG_EFI_STUB=y`)** with an integrated initramfs containing `image.squashfs` and an `overlayfs` live root.
- **Pre-configured `gentoo-x32-overlay`** at `/var/db/repos/gentoo-x32-overlay` with `/etc/portage/repos.conf/gentoo-x32-overlay.conf` and `/etc/portage/patches` symlinked.
- **Edera Sprout UEFI Bootloader** (`sprout.efi` at `\EFI\BOOT\BOOTX64.EFI` with `\sprout.toml`) in the generated FAT32 ESP image, plus `/usr/lib/sprout/sprout.efi` inside the live rootfs.

## Local Build & QEMU Test

```bash
# Build minimal and/or desktop
./scripts/build.sh minimal
./scripts/build.sh desktop

# Boot in QEMU with OVMF + KVM
./scripts/test-qemu.sh minimal
./scripts/test-qemu.sh desktop
```
