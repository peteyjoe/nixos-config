{ lib, pkgs, ... }:

# Secure Boot with lanzaboote and our own sbctl keys.
#
# The keys live in /var/lib/sbctl and are created once by hand with
# `sudo sbctl create-keys` before the first rebuild with this file.
# See modules/fortnite-eac/README.md for the full setup.
{
  # Lanzaboote replaces the systemd-boot module (enabled in
  # hardware-configuration.nix).
  boot.loader.systemd-boot.enable = lib.mkForce false;

  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
  };

  environment.systemPackages = with pkgs; [
    sbctl
    efibootmgr
    tpm2-tools
  ];
}
