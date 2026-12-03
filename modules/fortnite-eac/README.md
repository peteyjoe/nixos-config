# Fortnite (Easy Anti-Cheat Linux v2) on big-juan

Fortnite's Linux beta (December 2, 2026) uses Easy Anti-Cheat Linux v2. It only
starts a match if the boot session was verified by a Secure Boot key that Epic
trusts. It also needs TPM 2.0, measured boot, IOMMU, lockdown integrity mode,
kexec disabled, the BPF LSM, and only signed kernel modules. Epic has tested
CachyOS, so we borrow CachyOS's signed EAC kernel and signed systemd-boot.

```
normal boot: firmware -> lanzaboote systemd-boot (our key) -> NixOS (latest kernel)
EAC boot:    firmware -> CachyOS systemd-boot -> CachyOS EAC kernel -> NixOS ("fortnite" specialisation)
```

Nothing in the EAC boot may be verified by our own key. That's why it uses its
own firmware boot entry ("CachyOS EAC") instead of lanzaboote's menu.

Files:

- `hosts/big-juan/secure-boot.nix`: lanzaboote
- `default.nix`: the `fortnite` specialisation, the ESP install hook, `eac-boot`
- `packages.nix`: CachyOS's binaries (kernel, systemd-boot, CA certificate, `eac-status`)

## One-time setup

### 1. Create the Secure Boot keys

lanzaboote needs keys before the first rebuild:

```sh
sudo nix run nixpkgs#sbctl -- create-keys
```

The private keys end up in `/var/lib/sbctl`. Back up that directory somewhere
safe (it holds private keys).

### 2. Rebuild

```sh
sudo nixos-rebuild switch --flake .#big-juan
```

Use `switch`, not `boot`: activation copies the CachyOS EAC CA certificate to
`/var/lib/sbctl/keys/custom/db/`.

Check:

```sh
sudo sbctl verify         # BOOTX64.EFI, systemd-bootx64.efi and EFI/Linux/nixos-*.efi signed
ls /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der
efibootmgr | grep "CachyOS EAC"
```

`sbctl verify` reports `vmlinuz-linux-cachyos-eac` and
`EFI/cachyos-eac/systemd-bootx64.efi` as not signed. That's expected: it only
checks for our key. **Never run `sbctl sign` on those files.** EAC requires
them to carry only the CachyOS signature.

Reboot once to make sure lanzaboote boots normally (Secure Boot is still off).

### 3. Firmware settings (MSI MAG X670E TOMAHAWK WIFI)

```sh
systemctl reboot --firmware-setup
```

- **TPM:** Settings > Security > Trusted Computing: AMD fTPM enabled. It already
  is (`/dev/tpmrm0` exists).
- **IOMMU:** enabled under the AMD CBS / Advanced settings. It already is.
- **Secure Boot:** Settings > Security > Secure Boot:
  - Secure Boot: **Enabled**, Secure Boot Mode: **Custom**
  - **Image Execution Policy: "Deny Execute" for Fixed Media and Removable
    Media**, or Secure Boot Preset: **Maximum Security**, depending on the
    firmware version. MSI's default starts boot files without verifying them.
    Then the TPM log shows no certificate and EAC refuses to start.
  - Key Management: **Reset To Setup Mode** (delete the Platform Key). If there
    is a "Factory Key Provision" option, turn it off first so the firmware
    doesn't put the factory keys back.
- Save and boot NixOS.

### 4. Enroll the keys

```sh
sudo sbctl status         # Setup Mode: Enabled
sudo sbctl enroll-keys --microsoft --firmware-builtin --custom
```

- `--microsoft`: Microsoft's certificates. The GPU's option ROM is signed by
  Microsoft, so don't skip this.
- `--firmware-builtin`: MSI's factory keys (what CachyOS's `eac-setup` does on
  this kind of board).
- `--custom`: the CachyOS EAC CA.

If sbctl stops with `could not enroll built-in firmware keys`, nothing was
enrolled yet. Run the same command again without `--firmware-builtin`.

```sh
sudo sbctl list-enrolled-keys   # db must list "CachyOS EAC CA", your "Database Key" and Microsoft's CAs
```

Reboot, then:

```sh
bootctl status            # Secure Boot: enabled (user)
sudo eac-status           # ends with "The boot files are ready"
```

## Playing

```sh
sudo eac-boot
```

This boots the EAC entry once. Unlock LUKS as usual. Then:

```sh
uname -r                  # 7.3.5-2-cachyos-eac
sudo eac-status           # "All checks passed" / no [FAIL]
```

A `[WARN] IOMMU is bypassed by the AMD GPU` is the kernel default for AMD GPUs.
CachyOS users get it too.

Start the **Epic Games Launcher** (`epic-games-launcher`), sign in, install
Fortnite and launch it. On the first launch it asks to install the Easy
Anti-Cheat service. Accept, and enter your password in the polkit prompt.

The next normal reboot goes back to the normal system.

Alternative without `eac-boot`: in the firmware's boot menu (F11), pick
"CachyOS EAC", then "Fortnite (EAC)" in its menu.

Do **not** start "Fortnite (EAC)" from the normal boot menu. It boots, but
through lanzaboote's systemd-boot (our key), so EAC rejects it.

## Limits of the EAC boot

- No VirtualBox, no out-of-tree modules, no hibernation (lockdown).
- It's the same NixOS system and the same home directory, just a different
  kernel and stricter kernel options.

## If something fails

- `eac-status` in the EAC boot names the failing check. Typical causes:
  - "Boot was not verified by CachyOS EAC CA" with nothing else listed: the
    MSI Image Execution Policy (step 3).
  - "not signed by CachyOS" or "Database Key": you booted the entry through
    lanzaboote's menu, or the firmware ignored BootNext.
- The EAC service install is the least tested part on NixOS. Epic doesn't
  document where it installs the service, and `/etc/systemd/system` is
  read-only on NixOS. If it fails, start the launcher from a terminal and keep
  its output and `journalctl -b`. The fix is then probably a declarative
  systemd unit for whatever it tried to install.

## Updating the EAC kernel

CachyOS deletes old packages from its mirror. The pinned kernel keeps working
as long as it's in the Nix store. After a nixpkgs update plus a garbage
collection, Nix may have to download it again and fail. Then (or whenever you
want a newer kernel):

1. Look up the current `linux-cachyos-eac` version at
   <https://mirror.cachyos.org/repo/x86_64/cachyos/>.
2. Change `kernelVersion` / `kernelPkgver` in `packages.nix`.
3. Update the two hashes (kernel and headers):
   `nix store prefetch-file <url>`.
4. Rebuild. The build checks that the kernel still carries only the CachyOS
   signature.

The same applies to `systemd-boot-cachyos-signed` (rarely updated).
