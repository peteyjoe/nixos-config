# CachyOS's Easy Anti-Cheat (Linux v2) boot files, repackaged for NixOS.
#
# Everything here is CachyOS's prebuilt binaries, used unmodified: EAC only
# accepts the kernel and systemd-boot with the CachyOS signature alone, so they
# must never be rebuilt, stripped or re-signed.
#
# Updating: CachyOS removes old versions from its mirrors, so bump `pkgver`
# (and the hashes) when the build starts failing to download, or when you want
# a newer kernel. The current versions are listed at
# https://mirror.cachyos.org/repo/x86_64/cachyos/ (search for "eac"). Get a new
# hash with:
#   nix store prefetch-file https://mirror.cachyos.org/repo/x86_64/cachyos/<file>
{
  lib,
  stdenvNoCC,
  fetchurl,
  runCommand,
  makeWrapper,
  zstd,
  kmod,
  sbsigntool,
  sbctl,
  tpm2-tools,
  openssl,
  coreutils,
  diffutils,
  gnugrep,
  gnused,
  gawk,
  gzip,
  glibc,
  systemd,
}:

let
  mirror = "https://mirror.cachyos.org/repo/x86_64/cachyos";

  fetchCachyPackage =
    { name, hash }:
    fetchurl {
      url = "${mirror}/${name}.pkg.tar.zst";
      inherit hash;
    };

  # The kernel and its modules. modDirVersion is what `uname -r` reports.
  kernelVersion = "7.3.5";
  kernelPkgver = "${kernelVersion}-2";
  modDirVersion = "${kernelPkgver}-cachyos-eac";

  kernelPackage = fetchCachyPackage {
    name = "linux-cachyos-eac-${kernelPkgver}-x86_64";
    hash = "sha256-i5PoJSXsbmdX1rHY+yLGG0cJ+7YjmuqZEX6d+ZIHi/k=";
  };

  # Only used for the kernel's .config, which NixOS reads to check features.
  headersPackage = fetchCachyPackage {
    name = "linux-cachyos-eac-headers-${kernelPkgver}-x86_64";
    hash = "sha256-F0nwT1vPCVEtlC9f8vEVgtZYlyl16UaV9VWWkyS51DA=";
  };

  unpackCachyPackage = ''
    tar --zstd -xf "$src"
  '';

  # The "CachyOS EAC CA" certificate, which signs the kernel and systemd-boot.
  # It has to be enrolled in the Secure Boot database (db).
  signingKey = stdenvNoCC.mkDerivation {
    pname = "cachyos-eac-signing-key";
    version = "1-2";

    src = fetchCachyPackage {
      name = "cachyos-eac-signing-key-1-2-any";
      hash = "sha256-qnr47+0KwggYoPxCMiFQckI3arqzJJusQVJN3ztLxI0=";
    };

    nativeBuildInputs = [ zstd ];
    unpackPhase = unpackCachyPackage;

    installPhase = ''
      runHook preInstall
      install -Dm644 -t $out/share/cachyos-eac \
        usr/share/cachyos-eac/cachyos-eac-ca.crt \
        usr/share/cachyos-eac/cachyos-eac-ca.der
      runHook postInstall
    '';

    meta.description = "CachyOS EAC CA certificate";
  };

  caCert = "${signingKey}/share/cachyos-eac/cachyos-eac-ca.crt";

  # EFI binaries must carry exactly one signature, made by the CachyOS EAC CA.
  checkCachySignature = file: ''
    sbverify --cert ${caCert} ${file}
    if [ "$(sbverify --list ${file} | grep -c '^signature')" -ne 1 ]; then
      echo "${file} must only carry the CachyOS signature" >&2
      exit 1
    fi
  '';

  # systemd-boot, signed by CachyOS. Only used for the EAC boot.
  systemdBootSigned = stdenvNoCC.mkDerivation {
    pname = "systemd-boot-cachyos-signed";
    version = "262.2_1-1";

    src = fetchCachyPackage {
      name = "systemd-boot-cachyos-signed-262.2_1-1-x86_64";
      hash = "sha256-VVOov5qZydkkFEFOmRT7A1YIrr8AnDea8NNnJXqt/KY=";
    };

    nativeBuildInputs = [
      zstd
      sbsigntool
    ];
    unpackPhase = unpackCachyPackage;

    installPhase = ''
      runHook preInstall
      install -Dm644 -t $out/lib/systemd/boot/efi \
        usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed
      runHook postInstall
    '';

    dontFixup = true;
    doInstallCheck = true;
    installCheckPhase = checkCachySignature "$out/lib/systemd/boot/efi/systemd-bootx64.efi.signed";

    meta = {
      description = "systemd-boot signed by the CachyOS EAC CA";
      license = lib.licenses.lgpl21Plus;
      sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      platforms = [ "x86_64-linux" ];
    };
  };

  configFile = runCommand "linux-cachyos-eac-${kernelPkgver}-config" {
    nativeBuildInputs = [ zstd ];
  } "tar --zstd -xOf ${headersPackage} usr/lib/modules/${modDirVersion}/build/.config > $out";

  # Same parser as nixpkgs' kernel builder. Reading the file at evaluation time
  # builds `configFile` first (import from derivation).
  configAttrs =
    let
      matchLine =
        line:
        let
          match = builtins.match "(CONFIG_[^=]+)=([ym])" line;
        in
        lib.optional (match != null) {
          name = builtins.elemAt match 0;
          value = builtins.elemAt match 1;
        };
    in
    lib.listToAttrs (lib.concatMap matchLine (lib.splitString "\n" (builtins.readFile configFile)));

  kernelConfig =
    let
      attrName = attr: "CONFIG_" + attr;
      getValue = attr: configAttrs.${attrName attr} or null;
    in
    {
      isSet = attr: configAttrs ? ${attrName attr};
      inherit getValue;
      isYes = attr: getValue attr == "y";
      isNo = attr: getValue attr == "n";
      isModule = attr: getValue attr == "m";
      isEnabled = attr: getValue attr == "y" || getValue attr == "m";
      isDisabled = attr: getValue attr == null || getValue attr == "n";
    }
    // configAttrs;

  # A kernel package in the shape NixOS expects (`boot.kernelPackages.kernel`).
  # The arguments are what NixOS passes through `kernel.override`. (Not
  # callPackage, which would fill in `kernelPatches` from pkgs.)
  kernel = lib.makeOverridable (
    {
      kernelPatches ? [ ],
      randstructSeed ? "",
      features ? { },
    }:
    assert lib.assertMsg (
      kernelPatches == [ ]
    ) "linux-cachyos-eac is a prebuilt, signed kernel and cannot be patched (boot.kernelPatches).";
    assert lib.assertMsg (
      randstructSeed == ""
    ) "linux-cachyos-eac is a prebuilt kernel, boot.kernel.randstructSeed cannot be used.";
    stdenvNoCC.mkDerivation {
      pname = "linux-cachyos-eac";
      version = kernelVersion;

      src = kernelPackage;

      nativeBuildInputs = [
        zstd
        sbsigntool
        kmod
      ];

      unpackPhase = ''
        tar --zstd -xf "$src" usr/lib/modules
      '';

      installPhase = ''
        runHook preInstall

        mkdir -p $out/lib
        mv usr/lib/modules $out/lib/modules
        mv $out/lib/modules/${modDirVersion}/vmlinuz $out/bzImage
        ln -s ${configFile} $out/config

        # nixpkgs' module aggregator merges the certificates of out-of-tree
        # modules into this file. The CachyOS modules have none.
        touch $out/lib/modules/${modDirVersion}/modules.cer

        # Arch runs depmod at install time, NixOS expects the kernel package
        # to ship the result.
        depmod -b $out -a ${modDirVersion}

        runHook postInstall
      '';

      # Stripping or patching would break the signatures of the kernel and
      # of every module.
      dontFixup = true;

      doInstallCheck = true;
      installCheckPhase = checkCachySignature "$out/bzImage";

      passthru = {
        inherit modDirVersion;
        stdenv = stdenvNoCC;
        config = kernelConfig;
        configfile = configFile;
        features = {
          efiBootStub = true;
          ia32Emulation = true;
          netfilterRPFilter = true;
        }
        // features;
        target = "bzImage";
        buildDTBs = false;
        isLTS = false;
        isZen = false;
        isHardened = false;
        kernelOlder = lib.versionOlder kernelVersion;
        kernelAtLeast = lib.versionAtLeast kernelVersion;
      };

      meta = {
        description = "CachyOS kernel for Easy Anti-Cheat Linux v2, signed by CachyOS";
        homepage = "https://wiki.cachyos.org/configuration/easy_anti_cheat/";
        license = lib.licenses.gpl2Only;
        sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
        platforms = [ "x86_64-linux" ];
      };
    }
  ) { };

  # CachyOS's checker for the EAC boot. It runs unmodified on NixOS because the
  # EAC kernel and systemd-boot are installed to the same paths on the ESP as
  # on CachyOS.
  eacStatus = stdenvNoCC.mkDerivation {
    pname = "eac-status";
    version = "0-unstable-2026-11-25";

    src = fetchurl {
      url = "https://raw.githubusercontent.com/CachyOS/CachyOS-Settings/eeaa3d95710c52d86b5a99707de808f02bde44d9/usr/bin/eac-status";
      hash = "sha256-gFHJGM470610/uDW/tsRiWZGaLaFoa1v2BuvcUGX8qI=";
    };

    dontUnpack = true;
    nativeBuildInputs = [ makeWrapper ];

    installPhase = ''
      runHook preInstall
      install -Dm755 $src $out/libexec/eac-status
      makeWrapper $out/libexec/eac-status $out/bin/eac-status \
        --set EAC_CA ${caCert} \
        --prefix PATH : ${
          lib.makeBinPath [
            sbctl
            sbsigntool
            tpm2-tools
            openssl
            coreutils
            diffutils
            gnugrep
            gnused
            gawk
            gzip
            glibc.bin
            systemd
          ]
        }
      runHook postInstall
    '';

    meta = {
      description = "Checks the Easy Anti-Cheat Linux v2 requirements (from CachyOS-Settings)";
      license = lib.licenses.gpl3Only;
      mainProgram = "eac-status";
    };
  };
in
{
  inherit
    kernel
    signingKey
    systemdBootSigned
    eacStatus
    ;
}
