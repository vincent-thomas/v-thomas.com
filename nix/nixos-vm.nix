{
  lib,
  modulesPath,
  pkgs,
  ...
}:
{
  imports = [
    "${modulesPath}/virtualisation/google-compute-config.nix"
  ];

  networking.hostName = "nixos-vm";
  time.timeZone = "UTC";

  disko.devices.disk.main = {
    type = "disk";
    device = lib.mkDefault "/dev/sda";
    content = {
      type = "gpt";
      partitions = {
        boot = {
          size = "1M";
          type = "EF02";
        };
        esp = {
          name = "ESP";
          size = "512M";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          name = "root";
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            extraArgs = [
              "-L"
              "nixos"
            ];
            mountpoint = "/";
          };
        };
      };
    };
  };

  # Override google-compute-config.nix / disko overlap on "/".
  fileSystems."/".device = lib.mkForce "/dev/disk/by-label/nixos";

  # Hybrid BIOS + removable UEFI GRUB (works on GCE Shielded VM without NVRAM).
  boot.loader = {
    timeout = lib.mkForce 2;
    efi.canTouchEfiVariables = false;
    grub = {
      enable = true;
      efiSupport = true;
      efiInstallAsRemovable = true;
      device = "/dev/sda";
      configurationLimit = lib.mkForce 5;
    };
  };

  zramSwap.enable = true;

  boot.kernelModules = [ "kvm-intel" ];

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
      trusted-users = [
        "root"
        "@wheel"
      ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };

  networking.firewall = {
    enable = lib.mkForce true;
    allowedTCPPorts = [ 22 ];
  };

  services.openssh.settings = {
    PermitRootLogin = "no";
    KbdInteractiveAuthentication = false;
  };

  users.users.vt = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "kvm"
    ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMEX1aZyODsUcHeE8VqzlSfSGrlLzTA4+TsUT1kxd5gU vt@vt-mbp"
      "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAHojElCcWd0vANz2bIHVcsU1zhAiQQRBe81bCa1s1APzzzaOMZrNsqDUEMeCtp0fP0+9R7ksjqSpJcPuTdn7vvbwQDzU0YOplXvBey1TIlDwvlwIaeemLVHvoukM80wRXj0D8iN9y055W+eFhD6c0QtYheVxUN2DzuW7D6UsBlA9ZUKXA== vincent@v-thomas.com"
    ];
  };

  security.sudo.wheelNeedsPassword = false;

  environment.systemPackages = with pkgs; [
    curl
    git
    htop
    jq
    ripgrep
    tmux
    vim
  ];

  system.stateVersion = "26.11";
}
