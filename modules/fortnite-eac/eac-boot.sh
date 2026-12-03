# Reboots once into the EAC boot path:
#   firmware -> CachyOS-signed systemd-boot -> CachyOS-signed kernel
# The next reboot after that starts the normal system again.
#
# Set by the module: ESP.

loader_efi_path='\EFI\cachyos-eac\systemd-bootx64.efi'

die() {
    echo "eac-boot: $*" >&2
    exit 1
}

[ "$(id -u)" -eq 0 ] || die "run this as root: sudo eac-boot"
[ -f "$ESP/loader/entries/cachyos-eac.conf" ] \
    || die "there is no EAC boot entry, run 'nixos-rebuild boot' or 'nixos-rebuild switch' first"

bootnum=$(efibootmgr -v | grep -iF "$loader_efi_path" \
    | sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\).*/\1/p' | head -n1)
[ -n "$bootnum" ] || die "the CachyOS EAC firmware boot entry is missing, run 'nixos-rebuild boot' to create it again"

# BootNext makes the firmware start the CachyOS-signed systemd-boot instead of
# lanzaboote's. It shares /loader with lanzaboote's systemd-boot, so the
# one-shot entry tells it to boot the EAC entry instead of the default.
efibootmgr --quiet --bootnext "$bootnum"
bootctl set-oneshot cachyos-eac.conf

# A reboot that does not start must not leave the EAC entry selected
if ! systemctl reboot; then
    efibootmgr --quiet --delete-bootnext || true
    bootctl set-oneshot "" || true
    die "the reboot did not start"
fi
