#!/usr/bin/env bash
# Build a plain Arch Linux ARM + KDE Plasma root filesystem for the gts7xl, with our kernel,
# firmware and device layer. Runs as root on the x86_64 host (qemu-aarch64 binfmt).
#
#   tools/build-kde-rootfs.sh carry          # as the user: firmware and identity from the tablet
#   sudo tools/build-kde-rootfs.sh stage     # verified ALARM tarball into WORK/root
#   sudo tools/build-kde-rootfs.sh setup     # packages, user, services, Flathub (chroot)
#   sudo tools/build-kde-rootfs.sh device    # kernel modules, firmware, device layer, identity
#   sudo tools/build-kde-rootfs.sh image     # WORK/kde-gts7xl.img (same UUIDs as now)
#   sudo tools/build-kde-rootfs.sh chroot [cmd...]
#
# Environment (defaults in brackets):
#   WORK [build/kde]   TARBALL [WORK/download/alarm.tar.gz]   KEYRING [WORK/keys/archlinuxarm.gpg]
#   KPKG [newest build/omarchy/pkg-r*/linux-gts7xl-*.pkg.tar.zst]
#   EXTRA_MODULE_APKS [r29 and r15 kernel apks: BOOT rollback and RECOVERY]
#   BACKUP [newest build/backup-pmos-*]  (boot filesystem and the two UUIDs)
#   HOST [poubelle]  (carry only)   USERNAME [tarpediem]
# Only "carry" talks to the tablet, and it only reads.
set -euo pipefail

root_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${WORK:-$root_dir/build/kde}
R=$WORK/root
TARBALL=${TARBALL:-$WORK/download/alarm.tar.gz}
KEYRING=${KEYRING:-$WORK/keys/archlinuxarm.gpg}
USERNAME=${USERNAME:-tarpediem}
HOST=${HOST:-poubelle}
CARRY=$WORK/carry/carry.tar
DEV=$root_dir/arch/gts7xl-device
log() { echo "[$(date +%T)] $*"; }

# Firmware with this tablet's calibration, the audio routing, the network, Bluetooth, SSH and
# Tailscale identities. Contains secrets: root-readable only on the tablet, 0600 here, never in git.
carry() {
	install -d -m700 "$(dirname "$CARRY")"
	(umask 077; ssh -o BatchMode=yes "$HOST" "sudo tar -C / --ignore-failed-read -cf - \
		usr/lib/firmware/qcom/sm8250/samsung \
		usr/share/alsa/ucm2/Samsung 'usr/share/alsa/ucm2/conf.d/sm8250' \
		usr/share/wireplumber/wireplumber.conf.d/51-gts7xl-speakers.conf \
		etc/NetworkManager/system-connections etc/cifs-credentials etc/fstab \
		etc/ssh/ssh_host_ed25519_key etc/ssh/ssh_host_ed25519_key.pub \
		etc/ssh/ssh_host_rsa_key etc/ssh/ssh_host_rsa_key.pub \
		etc/ssh/ssh_host_ecdsa_key etc/ssh/ssh_host_ecdsa_key.pub \
		etc/ssh/ssh_host_mldsa44_ed25519_key etc/ssh/ssh_host_mldsa44_ed25519_key.pub \
		home/$USERNAME/.ssh/authorized_keys etc/sudoers.d/90-$USERNAME-nopasswd \
		etc/modprobe.d/hid_apple.conf etc/gts7xl/bt-machine-id \
		etc/systemd/system/gts7xl-bt-addr.service.d var/lib/bluetooth var/lib/tailscale \
		etc/shadow" > "$CARRY.part")
	mv "$CARRY.part" "$CARRY"
	echo "carry: $(tar -tf "$CARRY" | wc -l) entries, $(du -h "$CARRY" | cut -f1)"
}

if [ "${1:-}" = carry ]; then carry; exit 0; fi

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
# Everything in a private mount namespace: no mount or unmount here can reach the host, and all
# vanish when the script exits (incident 2026-11-17).
if [ "${GTS7XL_NS:-}" != 1 ]; then
	export GTS7XL_NS=1
	exec unshare --mount --propagation private -- "$0" "$@"
fi
[ "$(findmnt -n -o PROPAGATION -M /)" = private ] || { echo "not in a private mount namespace" >&2; exit 1; }

mounted=()
mount_chroot() {
	mountpoint -q "$R" || { mount --bind "$R" "$R"; mounted+=("$R"); }
	mount --make-rprivate "$R"
	for d in proc sys dev dev/pts run tmp; do mkdir -p "$R/$d"; done
	mountpoint -q "$R/proc" || { mount -t proc proc "$R/proc"; mounted+=("$R/proc"); }
	mountpoint -q "$R/sys" || { mount --rbind /sys "$R/sys"; mount --make-rslave "$R/sys"; mounted+=("$R/sys"); }
	mountpoint -q "$R/dev" || { mount --rbind /dev "$R/dev"; mount --make-rslave "$R/dev"; mounted+=("$R/dev"); }
	mountpoint -q "$R/run" || { mount -t tmpfs tmpfs "$R/run"; mounted+=("$R/run"); }
	mountpoint -q "$R/tmp" || { mount -t tmpfs tmpfs "$R/tmp"; mounted+=("$R/tmp"); }
	install -Dm755 /usr/bin/qemu-aarch64-static "$R/usr/bin/qemu-aarch64-static"
	# ALARM ships resolv.conf as a link to systemd-resolved's stub, which does not run here.
	mkdir -p "$R/run/systemd/resolve"
	cp -L /etc/resolv.conf "$R/run/systemd/resolve/stub-resolv.conf"
	cp -L /etc/resolv.conf "$R/run/systemd/resolve/resolv.conf"
}
umount_chroot() {
	local i m rc=0
	# gpg-agent and friends started by pacman-key keep the tree busy.
	[ -d "$R/etc/pacman.d/gnupg" ] && chroot "$R" /usr/bin/gpgconf --homedir /etc/pacman.d/gnupg --kill all 2>/dev/null || true
	for ((i=${#mounted[@]}-1; i>=0; i--)); do
		mountpoint -q "${mounted[i]}" || continue
		umount -R "${mounted[i]}" || { echo "umount_chroot: cannot unmount ${mounted[i]} (busy?), left mounted" >&2; rc=1; }
	done
	mounted=()
	for m in /sys/fs/cgroup /dev/pts /dev/shm; do
		findmnt -n -M "$m" >/dev/null || { echo "umount_chroot: HOST LOST $m" >&2; rc=1; }
	done
	[ "$rc" = 0 ] || echo "umount_chroot: check findmnt before doing anything else" >&2
	rm -f "$R/usr/bin/qemu-aarch64-static"
}
trap umount_chroot EXIT
in_root() { chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/sbin HOME=/root TERM=xterm LANG=C.UTF-8 "$@"; }

stage() {
	[ -s "$TARBALL" ] && [ -s "$TARBALL.sig" ] || { echo "missing $TARBALL(.sig)" >&2; exit 1; }
	# Arch Linux ARM Build System key, checked against the keyring taken from the tablet.
	g=$(mktemp -d); chmod 700 "$g"
	GNUPGHOME=$g gpg -q --import "$KEYRING"
	GNUPGHOME=$g gpg --status-fd 1 --verify "$TARBALL.sig" "$TARBALL" 2>/dev/null |
		grep -q '^\[GNUPG:\] VALIDSIG 68B3537F39A313B3E574D06777193F152BDBE6A6 ' ||
		{ echo "bad signature on $TARBALL" >&2; exit 1; }
	gpgconf --homedir "$g" --kill all 2>/dev/null || true
	rm -rf "$g"
	[ ! -e "$R" ] || { echo "$R exists; remove it first" >&2; exit 1; }
	mkdir -p "$R"
	bsdtar --numeric-owner -xpf "$TARBALL" -C "$R"
	log "staged $(du -sh "$R" | cut -f1) (signature OK)"
}

PACKAGES=(
	base base-devel sudo openssh networkmanager bluez bluez-utils ufw tailscale
	pipewire pipewire-alsa pipewire-pulse wireplumber rtkit swh-plugins alsa-utils
	plasma-desktop plasma-workspace plasma-nm plasma-pa bluedevil kscreen powerdevil
	tuned-ppd kde-gtk-config breeze-gtk sddm sddm-kcm xdg-desktop-portal-kde
	kwallet-pam plasma-systemmonitor kinfocenter discover plasma-keyboard plasma-mobile papirus-icon-theme
	konsole dolphin ark kate gwenview okular spectacle filelight kdeconnect
	flatpak fuse2 fuse3
	firefox moonlight-qt mpv waydroid
	fish starship eza bat fd ripgrep fzf jq fastfetch btop git unzip man-db man-pages
	zram-generator iio-sensor-proxy upower avahi nss-mdns cifs-utils
	mesa vulkan-freedreno vulkan-tools linux-firmware linux-firmware-qcom
	noto-fonts noto-fonts-cjk noto-fonts-emoji ttf-jetbrains-mono-nerd
	kexec-tools usbutils i2c-tools libdrm
)

setup() {
	mount_chroot
	# qemu-user has no Landlock: pacman's download sandbox cannot start under it.
	grep -q '^DisableSandbox' "$R/etc/pacman.conf" || sed -i 's/^\[options\]$/[options]\nDisableSandbox/' "$R/etc/pacman.conf"
	sed -i "/^IgnorePkg/d; 0,/^\[options\]$/s||[options]\nIgnorePkg = linux linux-aarch64|" "$R/etc/pacman.conf"
	# Our kernel comes from linux-gts7xl and the boot chain is ABL + shim: no mkinitcpio here.
	mkdir -p "$R/etc/pacman.d/hooks"
	for h in 90-mkinitcpio-install.hook 60-mkinitcpio-remove.hook; do ln -sfn /dev/null "$R/etc/pacman.d/hooks/$h"; done
	in_root pacman-key --init
	in_root pacman-key --populate archlinuxarm
	in_root pacman -Rdd --noconfirm linux-aarch64 2>/dev/null || true
	rm -rf "$R"/boot/Image* "$R"/boot/dtbs "$R"/boot/initramfs* "$R"/usr/lib/modules/*-aarch64-ARCH
	in_root pacman -Syu --noconfirm > "$WORK/pacman-syu.log" 2>&1 || { tail -20 "$WORK/pacman-syu.log"; exit 1; }
	# Report anything the repositories do not have, instead of failing the whole set.
	have=() missing=()
	for p in "${PACKAGES[@]}"; do
		if in_root pacman -Si "$p" >/dev/null 2>&1; then have+=("$p"); else missing+=("$p"); fi
	done
	[ "${#missing[@]}" = 0 ] || log "NOT IN THE REPOSITORIES: ${missing[*]}"
	in_root pacman -S --noconfirm --needed "${have[@]}" > "$WORK/pacman-install.log" 2>&1 ||
		{ tail -30 "$WORK/pacman-install.log"; exit 1; }
	log "installed ${#have[@]} requested packages"
	# The tarball's default "alarm" user and root password "root" go away.
	in_root userdel -r alarm 2>/dev/null || true
	in_root passwd -l root >/dev/null
	if ! in_root id "$USERNAME" >/dev/null 2>&1; then
		in_root useradd -m -u 1000 -G wheel,video,render,input -s /usr/bin/fish "$USERNAME"
	fi
	# Login straight into Plasma (touch-only first use).
	mkdir -p "$R/etc/sddm.conf.d"
	printf '[Autologin]\nUser=%s\nSession=plasma\n\n[General]\nDisplayServer=wayland\n' "$USERNAME" > "$R/etc/sddm.conf.d/autologin.conf"
	# KDE saves "off" at shutdown and would restore it at every login
	mkdir -p "$R/etc/xdg"
	printf '[General]\nlaunchState=enable\n' > "$R/etc/xdg/bluedevilglobalrc"
	in_root systemctl disable systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service 2>/dev/null || true
	in_root systemctl enable sddm.service sshd.service NetworkManager.service bluetooth.service \
		tailscaled.service ufw.service systemd-resolved.service tuned.service tuned-ppd.service avahi-daemon.service
	in_root systemctl set-default graphical.target
	ln -sfn ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"
	# CachyOS-like: compressed swap in RAM.
	printf '[zram0]\nzram-size = min(ram / 2, 8192)\ncompression-algorithm = zstd\n' > "$R/etc/systemd/zram-generator.conf"
	printf 'vm.swappiness = 100\nvm.page-cluster = 0\n' > "$R/etc/sysctl.d/99-zram.conf"
	# Flathub for every user; AppImages run with fuse2 above.
	in_root flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
	log "flathub: $(in_root flatpak remotes --system --columns=name 2>/dev/null | tr '\n' ' ')"
	log "setup done"
}

device() {
	mount_chroot
	[ -s "$CARRY" ] || { echo "missing $CARRY: run '$0 carry' first" >&2; exit 1; }
	grep -q '^DisableSandbox' "$R/etc/pacman.conf" || sed -i 's/^\[options\]$/[options]\nDisableSandbox/' "$R/etc/pacman.conf"
	# Modules for the BOOT kernel (linux-gts7xl, with its dry-run write-boot hook) ...
	KPKG=${KPKG:-$(ls -v "$root_dir"/build/omarchy/pkg-r*/linux-gts7xl-*-aarch64.pkg.tar.zst | tail -1)}
	cp "$KPKG" "$R/tmp/"
	in_root pacman -U --noconfirm "/tmp/$(basename "$KPKG")" > "$WORK/pkg-linux.log" 2>&1 || { cat "$WORK/pkg-linux.log"; exit 1; }
	log "kernel package: $(in_root pacman -Q linux-gts7xl)"
	# ... and, outside pacman, for the BOOT rollback and the RECOVERY kernel.
	pm=/home/${SUDO_USER:-$USERNAME}/.local/var/pmbootstrap/packages/edge/aarch64
	for a in ${EXTRA_MODULE_APKS:-$pm/linux-samsung-gts7xl-7.3.4-r29.apk $pm/linux-samsung-gts7xl-7.3.4-r15.apk}; do
		t=$(mktemp -d); tar -xzf "$a" -C "$t" usr/lib/modules 2>/dev/null
		for d in "$t"/usr/lib/modules/*; do
			r=$(basename "$d"); [ -e "$R/usr/lib/modules/$r" ] && continue
			cp -a "$d" "$R/usr/lib/modules/"; chown -R 0:0 "$R/usr/lib/modules/$r"; in_root depmod -a "$r"
			log "fallback modules $r"
		done
		rm -rf "$t"
	done
	# Everything carried over from the tablet: firmware, audio routing, identities.
	t=$(mktemp -d); chmod 700 "$t"
	tar --numeric-owner -xpf "$CARRY" -C "$t"
	for d in usr/lib/firmware/qcom/sm8250/samsung usr/share/alsa/ucm2/Samsung usr/share/alsa/ucm2/conf.d/sm8250 \
		etc/NetworkManager/system-connections etc/cifs-credentials var/lib/bluetooth var/lib/tailscale \
		etc/systemd/system/gts7xl-bt-addr.service.d usr/share/wireplumber/wireplumber.conf.d/51-gts7xl-speakers.conf; do
		[ -e "$t/$d" ] || { log "carry: no $d"; continue; }
		mkdir -p "$R/$(dirname "$d")"
		cp -a "$t/$d" "$R/$(dirname "$d")/"
	done
	chown -R 0:0 "$R/usr/lib/firmware/qcom/sm8250/samsung" "$R/usr/share/alsa/ucm2/Samsung"
	for f in etc/ssh/ssh_host_* "etc/sudoers.d/90-$USERNAME-nopasswd" etc/modprobe.d/hid_apple.conf etc/gts7xl/bt-machine-id; do
		for g in "$t"/$f; do
			[ -e "$g" ] || continue
			mkdir -p "$R/$(dirname "$f")"; cp -a "$g" "$R/$(dirname "$f")/"
		done
	done
	# Same password as on the previous system (the hash only).
	h=$(awk -F: -v u="$USERNAME" '$1 == u { print $2 }' "$t/etc/shadow")
	[ -n "$h" ] && printf '%s:%s\n' "$USERNAME" "$h" | in_root chpasswd -e && log "password carried over"
	if [ -s "$t/home/$USERNAME/.ssh/authorized_keys" ]; then
		install -d -m700 -o 1000 -g 1000 "$R/home/$USERNAME/.ssh"
		install -m600 -o 1000 -g 1000 "$t/home/$USERNAME/.ssh/authorized_keys" "$R/home/$USERNAME/.ssh/authorized_keys"
	fi
	# NAS mounts of the previous fstab (cifs lines only).
	grep -E '[[:space:]]cifs[[:space:]]' "$t/etc/fstab" > "$WORK/fstab-cifs" || true
	for m in $(awk '{print $2}' "$WORK/fstab-cifs"); do mkdir -p "$R$m"; done
	rm -rf "$t"
	# Sensors: hexagonrpcd package, SLPI firmware and the registry file tree.
	HEXAGONRPCD_PKG=${HEXAGONRPCD_PKG:-$(ls "$root_dir"/build/omarchy/pkg-r2*/hexagonrpcd-*-aarch64.pkg.tar.* 2>/dev/null | tail -1)}
	cp "$HEXAGONRPCD_PKG" "$R/tmp/"
	in_root pacman -U --noconfirm "/tmp/$(basename "$HEXAGONRPCD_PKG")" > "$WORK/pkg-hexagonrpcd.log" 2>&1 &&
		log "installed $(basename "$HEXAGONRPCD_PKG")" || { cat "$WORK/pkg-hexagonrpcd.log"; exit 1; }
	"$root_dir/tools/install-sensors.sh" "$R" && log "sensors: SLPI firmware + hexagonfs installed"
	[ -s "$root_dir/build/rebutos-motd.ansi" ] && install -m644 "$root_dir/build/rebutos-motd.ansi" "$R/etc/motd"
	# Device layer (bt address, power key, keyboard Esc, polkit, sshd, Plasma defaults).
	"$DEV/install.sh" "$R" "$USERNAME"
	in_root ufw allow ssh >/dev/null 2>&1 || true
	sed -i '/^DisableSandbox$/d' "$R/etc/pacman.conf"
	log "device layer installed"
}

# No loop device and no mount: the desktop's automounter grabbed the image's partitions
# when it was built that way. mke2fs fills each filesystem from a directory (-d).
image() {
	boot_uuid=$(sed -n 's/^pmos_boot_uuid=//p' "$BACKUP/cmdline-uuids.txt")
	root_uuid=$(sed -n 's/^pmos_root_uuid=//p' "$BACKUP/cmdline-uuids.txt")
	[ -n "$boot_uuid" ] && [ -n "$root_uuid" ] || { echo "UUIDs not found in $BACKUP" >&2; exit 1; }
	[ -z "$(findmnt -rn -o TARGET | grep -F "$R")" ] || { echo "$R has mounts" >&2; exit 1; }
	{
		printf '# gts7xl: root found by the pmOS initramfs (pmos_root_uuid).\n'
		printf 'UUID=%s\t/\text4\tdefaults,noatime\t0 1\n' "$root_uuid"
		cat "$WORK/fstab-cifs" 2>/dev/null || true
	} > "$R/etc/fstab"
	rm -rf "$R"/var/cache/pacman/pkg/* "$R"/var/log/pacman.log
	used=$(du -sx -B1 "$R" | cut -f1)
	root_mib=$(( used / 1048576 * 13 / 10 + 2048 ))
	img=$WORK/kde-gts7xl.img
	parts=$(mktemp -d "$WORK/parts.XXXXXX")
	mkdir "$parts/boot"
	# p1: the pmOS boot filesystem as it is on the tablet (the pmOS initramfs reads it).
	zstd -dc "$BACKUP/pmos-boot.tar.zst" | tar --numeric-owner -xp -C "$parts/boot"
	mke2fs -q -F -t ext2 -b 4096 -U "$boot_uuid" -L pmOS_boot -d "$parts/boot" "$parts/p1" 480M
	mke2fs -q -F -t ext4 -b 4096 -U "$root_uuid" -L pmOS_root -d "$R" "$parts/p2" "${root_mib}M"
	e2fsck -fn "$parts/p1" > /dev/null
	e2fsck -fn "$parts/p2" > /dev/null
	# Same layout as before: 4096-byte sectors, p1 at LBA 2048 (480 MiB), p2 after it.
	rm -f "$img"
	truncate -s $(( (8 + 480 + root_mib + 8) * 1048576 )) "$img"
	sfdisk --sector-size 4096 -q "$img" <<-EOF
		label: gpt
		start=2048, size=$((480 * 256)), name=primary
		start=$((2048 + 480 * 256)), size=$((root_mib * 256)), name=primary
	EOF
	dd if="$parts/p1" of="$img" bs=4096 seek=2048 conv=notrunc,sparse status=none
	dd if="$parts/p2" of="$img" bs=4096 seek=$((2048 + 480 * 256)) conv=notrunc,sparse status=none
	rm -rf "$parts"
	chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$img"
	chmod 600 "$img"
	(cd "$WORK" && sha256sum kde-gts7xl.img > kde-gts7xl.img.sha256 && cat kde-gts7xl.img.sha256)
	log "image: $img ($(du -h --apparent-size "$img" | cut -f1)), root $root_mib MiB, boot $boot_uuid, root $root_uuid"
}

BACKUP=${BACKUP:-$(ls -d "$root_dir"/build/backup-pmos-* 2>/dev/null | tail -1)}
case ${1:-} in
stage) stage ;;
setup) setup ;;
device) device ;;
image) image ;;
chroot) shift; mount_chroot; in_root "${@:-/bin/bash}" ;;
mounttest) mount_chroot; findmnt -rn -o TARGET,PROPAGATION | grep -F "$R" | sort; umount_chroot ;;
*) sed -n '2,20p' "$0"; exit 2 ;;
esac
