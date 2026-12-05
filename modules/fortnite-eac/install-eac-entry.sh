# Installs the EAC boot path on the ESP, after lanzaboote has installed the
# normal entries. Called with the toplevel of the new default system.
#
# Set by the module: ESP, SPEC_NAME, SDBOOT_SIGNED, FIRMWARE_LABEL,
# TOUCH_EFI_VARIABLES.
#
# Layout (the same paths that CachyOS uses, so `eac-status` works as is):
#   /EFI/cachyos-eac/systemd-bootx64.efi   CachyOS-signed systemd-boot
#   /vmlinuz-linux-cachyos-eac             CachyOS-signed kernel
#   /initramfs-linux-cachyos-eac.img       initrd of the specialisation
#   /loader/entries/cachyos-eac.conf       boot entry
#
# lanzaboote only garbage-collects EFI/nixos and EFI/Linux/nixos-*, so it leaves
# these files alone.

toplevel=${1:?usage: install-eac-entry <toplevel>}
spec="$toplevel/specialisation/$SPEC_NAME"
entry="$ESP/loader/entries/cachyos-eac.conf"
loader_efi_path='\EFI\cachyos-eac\systemd-bootx64.efi'

# `nixos-rebuild switch --specialisation fortnite` passes the specialisation
# itself, which has no specialisation/ directory. nixos-rebuild has already
# pointed the system profile at the new parent system, so use that.
if [ ! -e "$spec/kernel" ]; then
    spec=/nix/var/nix/profiles/system/specialisation/$SPEC_NAME
fi
if [ ! -e "$spec/kernel" ]; then
    echo "install-eac-entry: no '$SPEC_NAME' specialisation in $toplevel or the system profile, leaving the EAC entry unchanged" >&2
    exit 0
fi
spec=$(readlink -f "$spec")

# Write $2 from $1 atomically, only if it changed
install_file() {
    local src=$1 dst=$2

    if cmp -s "$src" "$dst"; then
        return
    fi
    mkdir -p "$(dirname "$dst")"
    install -m644 "$src" "$dst.tmp"
    sync "$dst.tmp"
    mv -f "$dst.tmp" "$dst"
}

install_file "$SDBOOT_SIGNED" "$ESP/EFI/cachyos-eac/systemd-bootx64.efi"
install_file "$(readlink -f "$spec/kernel")" "$ESP/vmlinuz-linux-cachyos-eac"

initrd=$(readlink -f "$spec/initrd")
if [ -x "$spec/append-initrd-secrets" ]; then
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    cat "$initrd" > "$tmp"
    "$spec/append-initrd-secrets" "$tmp"
    initrd=$tmp
fi
install_file "$initrd" "$ESP/initramfs-linux-cachyos-eac.img"

options="init=$spec/init $(cat "$spec/kernel-params")"
tmp_entry=$(mktemp)
cat > "$tmp_entry" <<EOF
title    Fortnite (EAC) - start with: sudo eac-boot
version  $(basename "$(readlink -f "$spec/kernel-modules/lib/modules/"*)")
sort-key zz-cachyos-eac
linux    /vmlinuz-linux-cachyos-eac
initrd   /initramfs-linux-cachyos-eac.img
options  $options
EOF
install_file "$tmp_entry" "$entry"
rm -f "$tmp_entry"

# The firmware boot entry for the CachyOS-signed systemd-boot. It is not added
# to BootOrder; eac-boot selects it for one boot with BootNext.
if [ "$TOUCH_EFI_VARIABLES" = 1 ] && [ -d /sys/firmware/efi/efivars ]; then
    if ! efibootmgr -v | grep -qiF "$loader_efi_path"; then
        dev=$(findmnt -no SOURCE "$ESP")
        disk="/dev/$(lsblk -no PKNAME "$dev")"
        part=$(cat "/sys/class/block/$(basename "$dev")/partition")
        if efibootmgr --quiet --create-only --disk "$disk" --part "$part" \
            --label "$FIRMWARE_LABEL" --loader "$loader_efi_path"; then
            echo "install-eac-entry: created the '$FIRMWARE_LABEL' firmware boot entry"
        else
            echo "install-eac-entry: warning: could not create the '$FIRMWARE_LABEL' firmware boot entry" >&2
        fi
    fi
fi
