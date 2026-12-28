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
    allowedUDPPorts = [ 51820 ];
    trustedInterfaces = [ "wt0" ];
    checkReversePath = "loose";
  };

  services.openssh.settings = {
    PermitRootLogin = "no";
    KbdInteractiveAuthentication = false;
  };

  users.users.vt = {
    isNormalUser = true;
    linger = true;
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

  services.netbird = {
    enable = true;
    ui.enable = false;
    clients.default.login = {
      enable = true;
      setupKeyFile = "/run/netbird-setup-key/key";
      systemdDependencies = [ "netbird-setup-key.service" ];
    };
  };

  # Ensure `nixos-rebuild switch` runs login even when netbird.service is already active.
  systemd.services.netbird-login.wantedBy = [ "multi-user.target" ];

  systemd.services.netbird-setup-key = {
    description = "Fetch NetBird setup key from GCP Secret Manager";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "netbird-setup-key";
      RuntimeDirectoryMode = "0700";
    };
    path = with pkgs; [
      coreutils
      curl
      jq
    ];
    script = ''
      set -euo pipefail
      meta="http://169.254.169.254/computeMetadata/v1"
      project="$(curl -fsSL -H 'Metadata-Flavor: Google' "$meta/project/project-id")"
      token="$(curl -fsSL -H 'Metadata-Flavor: Google' "$meta/instance/service-accounts/default/token" | jq -r .access_token)"
      umask 077
      curl -fsSL -H "Authorization: Bearer $token" \
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/netbird-setup-key/versions/latest:access" \
        | jq -r .payload.data | base64 -d | tr -d '\r\n' > /run/netbird-setup-key/key
    '';
  };

  services.rex = {
    enable = true;
    user = "vt";
    group = "users";
  };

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
