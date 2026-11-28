#!/usr/bin/env bash
set -euo pipefail

VARIANT="${1:-minimal}"
KVER="${KVER:-6.12.20}"
SPROUT_VERSION="${SPROUT_VERSION:-v0.0.31}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/work/${VARIANT}"
OUT_DIR="${ROOT_DIR}/out/${VARIANT}"

case "$VARIANT" in
    minimal)
        BASE_IMAGE="docker.io/kennycheng/gentoo-stage3:x32-systemd"
        EXT4_MB=2560
        TAR_MB=2560
        ;;
    desktop)
        BASE_IMAGE="docker.io/kennycheng/gentoo-stage4:x32-systemd"
        EXT4_MB=12288
        TAR_MB=12288
        ;;
    *)
        echo "Unknown variant: $VARIANT (expected minimal or desktop)" >&2
        exit 1
        ;;
esac

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}/rootfs" "${WORK_DIR}/initramfs" "${OUT_DIR}"

echo "=== [1/6] Exporting ${BASE_IMAGE} rootfs without executing x32 binaries ==="
for attempt in 1 2 3; do docker pull "${BASE_IMAGE}" && break || sleep 15; done
CID="$(docker create "${BASE_IMAGE}")"
trap 'docker rm -f "${CID}" >/dev/null 2>&1 || true' EXIT
docker export "${CID}" | tar -xf - -C "${WORK_DIR}/rootfs"
docker rm -f "${CID}" >/dev/null 2>&1 || true

echo "=== [2/6] Pre-populating gentoo-x32-overlay and edera-dev/sprout ==="
rm -rf "${WORK_DIR}/rootfs/var/db/repos/gentoo-x32-overlay"
git clone --depth 1 https://github.com/hkbu-kennycheng/gentoo-x32-overlay.git \
    "${WORK_DIR}/rootfs/var/db/repos/gentoo-x32-overlay"

curl -fSL "https://github.com/edera-dev/sprout/releases/download/${SPROUT_VERSION}/sprout-x86_64.efi" \
    -o "${OUT_DIR}/sprout.efi"
mkdir -p "${WORK_DIR}/rootfs/usr/lib/sprout"
cp "${OUT_DIR}/sprout.efi" "${WORK_DIR}/rootfs/usr/lib/sprout/sprout.efi"

cat << 'QEMU_SETUP' > "${WORK_DIR}/rootfs/usr/local/sbin/x32-qemu-setup.sh"
#!/bin/sh
set -eu
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev || true

VARIANT="$(cat /etc/x32-variant)"
echo "gentoo-x32-${VARIANT}" > /etc/hostname

mkdir -p /etc/portage/repos.conf /var/db/repos
cat << 'REPOS' > /etc/portage/repos.conf/gentoo-x32-overlay.conf
[gentoo-x32-overlay]
location = /var/db/repos/gentoo-x32-overlay
sync-type = git
sync-uri = https://github.com/hkbu-kennycheng/gentoo-x32-overlay.git
auto-sync = yes
REPOS

if [ ! -e /etc/portage/patches ]; then
    ln -s /var/db/repos/gentoo-x32-overlay/profiles/x32/patches /etc/portage/patches
fi

echo "root:gentoo" | chpasswd

mkdir -p /etc/systemd/system/getty@tty1.service.d \
         /etc/systemd/system/serial-getty@ttyS0.service.d \
         /etc/systemd/system/getty.target.wants \
         /etc/systemd/system/multi-user.target.wants \
         /etc/systemd/network

printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --noclear %%I $TERM\n' \
    > /etc/systemd/system/getty@tty1.service.d/autologin.conf
printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --local-line --autologin root --keep-baud 115200,57600,38400,9600 %%I $TERM\n' \
    > /etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf
ln -sf /usr/lib/systemd/system/serial-getty@.service \
    /etc/systemd/system/getty.target.wants/serial-getty@ttyS0.service

printf '[Match]\nName=en* eth*\n\n[Network]\nDHCP=yes\n' \
    > /etc/systemd/network/20-wired.network
ln -sf /usr/lib/systemd/system/systemd-networkd.service \
    /etc/systemd/system/multi-user.target.wants/systemd-networkd.service
ln -sf /usr/lib/systemd/system/systemd-resolved.service \
    /etc/systemd/system/multi-user.target.wants/systemd-resolved.service

rm -rf /var/cache/distfiles/* /var/cache/binpkgs/* /tmp/* /var/tmp/* /etc/x32-variant
rm -f /usr/local/sbin/x32-qemu-setup.sh

echo "=== Exporting configured x32 rootfs from QEMU ==="
tar --numeric-owner -cf /dev/vdb -C / \
    --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./run \
    --exclude=./lost+found .
sync
echo "X32_QEMU_SETUP_OK"
poweroff -f
QEMU_SETUP
chmod 0755 "${WORK_DIR}/rootfs/usr/local/sbin/x32-qemu-setup.sh"
echo "${VARIANT}" > "${WORK_DIR}/rootfs/etc/x32-variant"

echo "=== [3/6] Building x86_64 Linux ${KVER} kernel (CONFIG_X86_X32_ABI=y, EFI_STUB=y) ==="
KSRC_DIR="${ROOT_DIR}/work/linux-${KVER}"
if [ ! -f "${KSRC_DIR}/arch/x86/boot/bzImage" ]; then
    mkdir -p "${KSRC_DIR}"
    curl -fSL "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-${KVER}.tar.xz" -o "${WORK_DIR}/linux.tar.xz"
    tar -xf "${WORK_DIR}/linux.tar.xz" -C "${KSRC_DIR}" --strip-components=1
    rm -f "${WORK_DIR}/linux.tar.xz"
    make -C "${KSRC_DIR}" ARCH=x86_64 defconfig
    "${KSRC_DIR}/scripts/config" --file "${KSRC_DIR}/.config" \
        --enable CONFIG_64BIT \
        --enable CONFIG_X86_X32_ABI \
        --enable CONFIG_EFI \
        --enable CONFIG_EFI_STUB \
        --enable CONFIG_EFI_MIXED \
        --enable CONFIG_CMDLINE_BOOL \
        --set-str CONFIG_CMDLINE "console=tty0 console=ttyS0,115200n8" \
        --enable CONFIG_RD_XZ \
        --enable CONFIG_RD_GZIP \
        --enable CONFIG_SQUASHFS \
        --enable CONFIG_SQUASHFS_XZ \
        --enable CONFIG_SQUASHFS_ZSTD \
        --enable CONFIG_OVERLAY_FS \
        --enable CONFIG_EXT4_FS \
        --enable CONFIG_BLK_DEV_LOOP \
        --enable CONFIG_TMPFS \
        --enable CONFIG_TMPFS_POSIX_ACL \
        --enable CONFIG_TMPFS_XATTR \
        --enable CONFIG_DEVTMPFS \
        --enable CONFIG_DEVTMPFS_MOUNT \
        --enable CONFIG_CGROUPS \
        --enable CONFIG_NAMESPACES \
        --enable CONFIG_FHANDLE \
        --enable CONFIG_DMIID \
        --enable CONFIG_AUTOFS_FS \
        --enable CONFIG_FB \
        --enable CONFIG_FB_EFI \
        --enable CONFIG_DRM \
        --enable CONFIG_DRM_SIMPLEDRM \
        --enable CONFIG_FRAMEBUFFER_CONSOLE \
        --enable CONFIG_SERIAL_8250 \
        --enable CONFIG_SERIAL_8250_CONSOLE \
        --enable CONFIG_VIRTIO_PCI \
        --enable CONFIG_VIRTIO_BLK \
        --enable CONFIG_VIRTIO_NET \
        --enable CONFIG_HW_RANDOM \
        --enable CONFIG_HW_RANDOM_VIRTIO \
        --enable CONFIG_E1000 \
        --enable CONFIG_E1000E
    make -C "${KSRC_DIR}" ARCH=x86_64 olddefconfig
    make -C "${KSRC_DIR}" -j"$(nproc)" ARCH=x86_64 bzImage
fi
BZIMAGE="${KSRC_DIR}/arch/x86/boot/bzImage"

echo "=== [4/6] Configuring Gentoo x32 rootfs inside QEMU ==="
truncate -s "${EXT4_MB}M" "${WORK_DIR}/rootfs.ext4"
mke2fs -t ext4 -q -F -d "${WORK_DIR}/rootfs" "${WORK_DIR}/rootfs.ext4"
truncate -s "${TAR_MB}M" "${WORK_DIR}/rootfs-configured.tar"

KVM_ARGS=""
if [ -e /dev/kvm ]; then
    KVM_ARGS="-enable-kvm -cpu host"
fi

qemu-system-x86_64 \
    ${KVM_ARGS} \
    -m 2048 \
    -smp "$(nproc)" \
    -kernel "${BZIMAGE}" \
    -drive "format=raw,if=virtio,file=${WORK_DIR}/rootfs.ext4" \
    -drive "format=raw,if=virtio,file=${WORK_DIR}/rootfs-configured.tar" \
    -append "root=/dev/vda rw console=ttyS0 init=/bin/sh -- /usr/local/sbin/x32-qemu-setup.sh" \
    -nographic -no-reboot | tee "${WORK_DIR}/qemu-build.log"

grep -q "X32_QEMU_SETUP_OK" "${WORK_DIR}/qemu-build.log"

echo "=== [5/6] Packing image.squashfs and assembling UKI (${VARIANT}) ==="
rm -rf "${WORK_DIR}/rootfs"
mkdir -p "${WORK_DIR}/rootfs" "${WORK_DIR}/initramfs/bin" "${WORK_DIR}/initramfs/dev" \
         "${WORK_DIR}/initramfs/proc" "${WORK_DIR}/initramfs/sys" \
         "${WORK_DIR}/initramfs/mnt" "${WORK_DIR}/initramfs/newroot"

tar --numeric-owner -xf "${WORK_DIR}/rootfs-configured.tar" -C "${WORK_DIR}/rootfs"
rm -f "${WORK_DIR}/rootfs.ext4" "${WORK_DIR}/rootfs-configured.tar"

cp /bin/busybox "${WORK_DIR}/initramfs/bin/busybox"
cat << 'INITSCRIPT' > "${WORK_DIR}/initramfs/init"
#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /mnt/ro /mnt/rw /newroot
if ! mount -o loop,ro -t squashfs /image.squashfs /mnt/ro; then
    echo "ERROR: Failed to mount /image.squashfs"
    exec sh
fi
mount -t tmpfs -o mode=0755 tmpfs /mnt/rw
mkdir -p /mnt/rw/upper /mnt/rw/work
if ! mount -t overlay overlay -o lowerdir=/mnt/ro,upperdir=/mnt/rw/upper,workdir=/mnt/rw/work /newroot; then
    echo "ERROR: Failed to mount overlayfs"
    exec sh
fi
mkdir -p /newroot/dev /newroot/proc /newroot/sys
mount --move /dev /newroot/dev
mount --move /proc /newroot/proc
mount --move /sys /newroot/sys
exec switch_root /newroot /sbin/init
INITSCRIPT
chmod 0755 "${WORK_DIR}/initramfs/init"

if [ "${VARIANT}" = "desktop" ]; then
    mksquashfs "${WORK_DIR}/rootfs" "${WORK_DIR}/initramfs/image.squashfs" -comp xz -b 1M -noappend \
        -wildcards -e \
        'usr/lib/firmware/*' 'var/db/repos/gentoo/*' \
        'usr/share/doc/*' 'usr/share/gtk-doc/*' 'usr/share/man/*' 'usr/share/info/*' \
        'usr/include/*' 'usr/lib/*.a' 'usr/lib64/*.a' 'usr/libx32/*.a'
else
    mksquashfs "${WORK_DIR}/rootfs" "${WORK_DIR}/initramfs/image.squashfs" -comp xz -b 1M -noappend
fi
ls -lh "${WORK_DIR}/initramfs/image.squashfs"

(cd "${WORK_DIR}/initramfs" && find . -print0 | cpio --null -o -H newc > "${WORK_DIR}/initrd.cpio")
ukify build \
    --linux="${BZIMAGE}" \
    --initrd="${WORK_DIR}/initrd.cpio" \
    --cmdline="console=tty0 console=ttyS0,115200n8" \
    --uname="${KVER}" \
    --os-release="@${WORK_DIR}/rootfs/etc/os-release" \
    --output="${OUT_DIR}/gentoo-x32-${VARIANT}.efi"

rm -rf "${WORK_DIR}"

echo "=== [6/6] Creating Sprout configuration and bootable FAT32 ESP image ==="
cat << SPROUT_TOML > "${OUT_DIR}/sprout.toml"
version = 1

[options]
menu-style = "simple"
menu-timeout = 3

[actions.boot-gentoo-x32]
chainload.path = "\\\\EFI\\\\Linux\\\\gentoo-x32-${VARIANT}.efi"
chainload.options = ["console=tty0", "console=ttyS0,115200n8"]

[entries.gentoo-x32]
title = "Gentoo Linux x32 (${VARIANT}, systemd)"
actions = ["boot-gentoo-x32"]
SPROUT_TOML

EFI_BYTES=$(stat -c %s "${OUT_DIR}/gentoo-x32-${VARIANT}.efi")
IMG_MB=$(( (EFI_BYTES / 1048576) + 64 ))
rm -f "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img"
truncate -s "${IMG_MB}M" "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img"
mkfs.vfat -F 32 -n "GENTOO_X32" "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img"
mmd -i "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img" ::/EFI ::/EFI/BOOT ::/EFI/Linux
mcopy -i "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img" "${OUT_DIR}/sprout.efi" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img" "${OUT_DIR}/sprout.toml" ::/sprout.toml
mcopy -i "${OUT_DIR}/gentoo-x32-${VARIANT}-esp.img" "${OUT_DIR}/gentoo-x32-${VARIANT}.efi" "::/EFI/Linux/gentoo-x32-${VARIANT}.efi"

ls -lh "${OUT_DIR}/"
