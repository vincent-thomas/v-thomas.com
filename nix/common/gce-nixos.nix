{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  fetchGcpSecret = import ./fetch-gcp-secret.nix { inherit pkgs; };
in
{
  imports = [
    "${modulesPath}/virtualisation/google-compute-config.nix"
  ];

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

  # Hybrid BIOS + removable UEFI GRUB (works on GCE Shielded VMs without NVRAM).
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
      options = lib.mkDefault "--delete-older-than 14d";
    };
  };

  networking.firewall = {
    enable = lib.mkForce true;
    allowedTCPPorts = [ 22 ];
  };

  # Real root-owned wrapper in /etc/ssh (sshd rejects /nix/store paths as group-writable).
  environment.etc."ssh/authorized_principals_command_google_oslogin" = {
    mode = "0755";
    text = ''
      #!/bin/sh
      exec ${pkgs.google-guest-oslogin}/bin/google_authorized_principals "$@"
    '';
  };

  services.openssh.settings = {
    PermitRootLogin = "no";
    KbdInteractiveAuthentication = false;
    MaxStartups = "30:50:100";
    # Enable GCP OS Login SSH certificates (used by gcloud for service accounts / WIF in CI).
    TrustedUserCAKeys = "/etc/ssh/oslogin_trustedca.pub";
    AuthorizedPrincipalsCommand = "/etc/ssh/authorized_principals_command_google_oslogin %u %k";
    AuthorizedPrincipalsCommandUser = "root";
  };

  # Keep google-guest-agent out of the OOM killer's path so /etc/ssh/oslogin_trustedca.pub
  # never stalls sshd certificate auth on small VMs.
  systemd.services.google-guest-agent.serviceConfig.OOMScoreAdjust = -900;

  users.users.vt = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMEX1aZyODsUcHeE8VqzlSfSGrlLzTA4+TsUT1kxd5gU vt@vt-mbp"
      "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAHojElCcWd0vANz2bIHVcsU1zhAiQQRBe81bCa1s1APzzzaOMZrNsqDUEMeCtp0fP0+9R7ksjqSpJcPuTdn7vvbwQDzU0YOplXvBey1TIlDwvlwIaeemLVHvoukM80wRXj0D8iN9y055W+eFhD6c0QtYheVxUN2DzuW7D6UsBlA9ZUKXA== vincent@v-thomas.com"
    ];
  };

  security.sudo.wheelNeedsPassword = false;

  # Allow local user `vt` to bypass GCP OS Login PAM checks while keeping
  # OS Login intact for IAP / GitHub Actions IAM accounts.
  security.pam.services.sshd.rules.account.local_vt = {
    order = 10500;
    control = "[success=2 default=ignore]";
    modulePath = "${pkgs.linux-pam}/lib/security/pam_succeed_if.so";
    args = [
      "quiet"
      "user"
      "="
      "vt"
    ];
  };

  sops = {
    useSystemdActivation = true;
    age = {
      keyFile = "/run/sops-age-key/key.txt";
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
  };

  systemd.services.sops-age-key = {
    description = "Fetch SOPS age key from GCP Secret Manager";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "sops-age-key";
      RuntimeDirectoryMode = "0700";
      ExecStart = "${lib.getExe fetchGcpSecret} ${config.networking.hostName}-sops-age-key /run/sops-age-key/key.txt";
    };
  };

  # Move sops-install-secrets out of sysinit.target so it can wait for
  # network-online.target / sops-age-key.service without a systemd ordering cycle.
  systemd.services.sops-install-secrets = {
    wantedBy = lib.mkForce [ "multi-user.target" ];
    requiredBy = lib.mkForce [ ];
    before = lib.mkForce [ "shutdown.target" ];
    after = [ "sops-age-key.service" ];
    requires = [ "sops-age-key.service" ];
  };

  system.stateVersion = "26.11";
}
