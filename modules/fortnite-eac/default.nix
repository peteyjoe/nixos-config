{
  config,
  lib,
  pkgs,
  ...
}:

# Fortnite on Linux (Easy Anti-Cheat Linux v2) on top of lanzaboote.
#
# EAC only lets a protected game start if the boot was verified by a key Epic
# trusts and the kernel is locked down. NixOS kernels are signed by our own
# lanzaboote key, which Epic does not trust, so this adds a second boot path
# that uses CachyOS's EAC kernel and systemd-boot, both signed by the
# "CachyOS EAC CA" (tested by Epic):
#
#   normal boot: firmware -> lanzaboote systemd-boot (our key) -> NixOS
#   EAC boot:    firmware -> CachyOS systemd-boot -> CachyOS kernel -> NixOS
#
# The EAC boot runs the `fortnite` specialisation of this system: the same
# NixOS, but with the CachyOS kernel and the EAC kernel options. Reboot into it
# with `sudo eac-boot`; the reboot after that starts the normal system again.
#
# See ./README.md for the one-time firmware and key setup.

let
  eacPkgs = pkgs.callPackage ./packages.nix { };

  specName = "fortnite";
  esp = config.boot.loader.efi.efiSysMountPoint;

  installEacEntry = pkgs.writeShellApplication {
    name = "install-eac-entry";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      efibootmgr
      gnugrep
      util-linux
    ];
    text = ''
      ESP=${lib.escapeShellArg esp}
      SPEC_NAME=${specName}
      SDBOOT_SIGNED=${eacPkgs.systemdBootSigned}/lib/systemd/boot/efi/systemd-bootx64.efi.signed
      FIRMWARE_LABEL="CachyOS EAC"
      TOUCH_EFI_VARIABLES=${if config.boot.loader.efi.canTouchEfiVariables then "1" else "0"}
    ''
    + builtins.readFile ./install-eac-entry.sh;
  };

  eacBoot = pkgs.writeShellApplication {
    name = "eac-boot";
    runtimeInputs = with pkgs; [
      efibootmgr
      gnugrep
      gnused
      systemd
    ];
    text = ''
      ESP=${lib.escapeShellArg esp}
    ''
    + builtins.readFile ./eac-boot.sh;
  };
in
{
  assertions = [
    {
      assertion = config.boot.lanzaboote.enable;
      message = "modules/fortnite-eac expects lanzaboote to manage Secure Boot.";
    }
    {
      assertion = esp == "/boot";
      message = "modules/fortnite-eac expects the ESP at /boot (systemd-boot reads the EAC kernel from it).";
    }
  ];

  # Install lanzaboote's entries as usual, then the EAC boot path.
  system.build.installBootLoader = lib.mkForce (
    pkgs.writeShellScript "install-bootloader-with-eac" ''
      set -euo pipefail
      ${config.boot.loader.external.installHook} "$@"
      ${lib.getExe installEacEntry} "$@"
    ''
  );

  # sbctl reads extra db certificates from keys/custom/db. It skips symlinks,
  # so copy the certificate there instead of linking it.
  systemd.tmpfiles.rules = [
    "d /var/lib/sbctl/keys/custom/db 0700 root root -"
    "C /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der 0600 root root - ${eacPkgs.signingKey}/share/cachyos-eac/cachyos-eac-ca.der"
  ];

  environment.systemPackages = [
    eacBoot
    eacPkgs.eacStatus
    pkgs.epic-games-launcher
  ];

  specialisation.${specName}.configuration = {
    system.nixos.tags = [ "fortnite-eac" ];

    boot.kernelPackages = lib.mkForce (
      (pkgs.linuxPackagesFor eacPkgs.kernel).extend (
        _: _: {
          # Userspace tools that nixpkgs builds from the kernel source, which
          # the prebuilt kernel does not have. They don't need to match the
          # running kernel exactly. (cpupower: powerManagement.cpuFreqGovernor)
          inherit (pkgs.linuxPackages_latest) cpupower;
        }
      )
    );

    # The options that CachyOS's eac-setup adds to its EAC entry.
    boot.kernelParams = [
      "lockdown=integrity"
      "iommu.passthrough=0"
      "intel_iommu=on"
      "module.sig_enforce=1"
      "sysctl.kernel.kexec_load_disabled=1"
    ];
    security.lsm = lib.mkForce [
      "landlock"
      "lockdown"
      "yama"
      "integrity"
      "bpf"
    ];

    # Also sets kernel.kexec_load_disabled and nohibernate (hibernation does
    # not work under lockdown anyway).
    security.protectKernelImage = true;

    # Only modules signed by CachyOS can be loaded in the EAC boot, so nothing
    # out of tree.
    boot.extraModulePackages = lib.mkForce [ ];
    virtualisation.virtualbox.host.enable = lib.mkForce false;

    # The Easy Anti-Cheat service installer (EasyAntiCheat_EOS_Setup, extracted
    # to /tmp by the game) is a generic dynamically linked Linux binary, which
    # NixOS's stub-ld refuses to run (exit 127). nix-ld's defaults cover the
    # libraries it links (libsystemd, libgcc_s, libc), and nix-ld falls back to
    # them without NIX_LD, which matters because pkexec clears the environment.
    programs.nix-ld.enable = true;

    # The installer re-runs itself as root through pkexec. It then installs
    # /usr/local/bin/easyanticheat_eos and easyanticheat_eos.{service,socket}
    # in /usr/lib/systemd/system (which this systemd reads) and runs
    # `systemctl daemon-reload`.
    security.polkit.enablePkexecWrapper = true;

    systemd.tmpfiles.rules = [
      # pkexec sets PATH=/usr/sbin:/usr/bin:/sbin:/bin:/root/bin, where NixOS
      # has no systemctl.
      "d /usr/sbin 0755 root root -"
      "L+ /usr/sbin/systemctl - - - - /run/current-system/sw/bin/systemctl"

      # The installer only creates the last level of its directories
      # (e.g. /usr/lib/systemd/system/sockets.target.d), and NixOS has no
      # /usr/lib or /usr/local.
      "d /usr/lib/systemd/system 0755 root root -"
      "d /usr/local/bin 0755 root root -"
    ];
  };
}
