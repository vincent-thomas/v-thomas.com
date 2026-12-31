{
  config,
  dotfiles,
  lib,
  llm-agents,
  modulesPath,
  pkgs,
  ...
}:
let
  agentPkgs = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
in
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
      extra-substituters = [ "https://cache.numtide.com" ];
      extra-trusted-public-keys = [
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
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
    interfaces.wt0.allowedTCPPorts = [ 7297 ];
    checkReversePath = "loose";
  };

  # Wrapper in /etc/ssh (real root-owned file, not /nix/store which sshd rejects as group-writable).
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
    # Enable GCP OS Login SSH certificates (used by gcloud for service accounts / WIF in CI).
    TrustedUserCAKeys = "/etc/ssh/oslogin_trustedca.pub";
    AuthorizedPrincipalsCommand = "/etc/ssh/authorized_principals_command_google_oslogin %u %k";
    AuthorizedPrincipalsCommandUser = "root";
  };

  programs.ssh = {
    knownHosts."github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
    extraConfig = ''
      Host github.com
        IdentityFile ~/.ssh/github
        IdentitiesOnly yes
    '';
  };

  sops = {
    defaultSopsFile = ./secrets/nixos-vm.yaml;
    useSystemdActivation = true;
    age = {
      keyFile = "/run/sops-age-key/key.txt";
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
    secrets.github_ssh_key = {
      path = "/home/vt/.ssh/github";
      owner = "vt";
      group = "users";
      mode = "0600";
    };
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
    };
    path = with pkgs; [
      coreutils
      curl
      jq
    ];
    script = ''
      set -euo pipefail
      meta="http://169.254.169.254/computeMetadata/v1"
      project="$(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H 'Metadata-Flavor: Google' "$meta/project/project-id")"
      token="$(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H 'Metadata-Flavor: Google' "$meta/instance/service-accounts/default/token" | jq -r .access_token)"
      umask 077
      curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H "Authorization: Bearer $token" \
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/nixos-vm-sops-age-key/versions/latest:access" \
        | jq -r .payload.data | base64 -d > /run/sops-age-key/key.txt
    '';
  };

  # Override sops-nix's default sysinit.target placement so sops-install-secrets
  # can wait for network-online.target / sops-age-key.service without a cycle.
  systemd.services.sops-install-secrets = {
    wantedBy = lib.mkForce [ "multi-user.target" ];
    requiredBy = lib.mkForce [ ];
    before = lib.mkForce [ "shutdown.target" ];
    after = [ "sops-age-key.service" ];
    requires = [ "sops-age-key.service" ];
  };

  programs.zsh.enable = true;

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };

  users.users.vt = {
    isNormalUser = true;
    linger = true;
    shell = pkgs.zsh;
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

  services.netbird = {
    enable = true;
    ui.enable = false;
    clients.default = {
      environment.NB_MANAGEMENT_URL = "https://netbird.h.v-thomas.com";
      config.ManagementURL = {
        Scheme = "https";
        Host = "netbird.h.v-thomas.com:443";
      };
      login = {
        enable = true;
        setupKeyFile = "/run/netbird-setup-key/key";
        systemdDependencies = [ "netbird-setup-key.service" ];
      };
    };
  };

  # Ensure `nixos-rebuild switch` restarts NetBird + refreshes setup key + re-enrolls
  # whenever the management server URL changes.
  systemd.services.netbird.restartTriggers = [
    config.environment.etc."netbird/config.d/50-nixos.json".source
  ];
  systemd.services.netbird-setup-key.restartTriggers = [
    config.environment.etc."netbird/config.d/50-nixos.json".source
  ];
  systemd.services.netbird-login = {
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [
      config.environment.etc."netbird/config.d/50-nixos.json".source
    ];
  };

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
      project="$(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H 'Metadata-Flavor: Google' "$meta/project/project-id")"
      token="$(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H 'Metadata-Flavor: Google' "$meta/instance/service-accounts/default/token" | jq -r .access_token)"
      umask 077
      curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H "Authorization: Bearer $token" \
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/netbird-setup-key/versions/latest:access" \
        | jq -r .payload.data | base64 -d | tr -d '\r\n' > /run/netbird-setup-key/key
    '';
  };

  services.rex = {
    enable = true;
    user = "vt";
    group = "users";
    extraListen = [ "0.0.0.0:7297" ];
    allowAnonymous = true;
  };

  # Declaratively link vincent-thomas/dotfiles (zsh, git, tmux) into ~vt.
  systemd.tmpfiles.rules = [
    "d /home/vt/.ssh 0700 vt users -"
    "d /home/vt/.config 0755 vt users -"
    "d /home/vt/.config/scripts 0755 vt users -"
    "L+ /home/vt/.zshrc - - - - ${dotfiles}/zsh/.zshrc"
    "L+ /home/vt/.zprofile - - - - ${dotfiles}/zsh/.zprofile"
    "L+ /home/vt/.gitconfig - - - - ${dotfiles}/git/.gitconfig"
    "L+ /home/vt/.tmux.conf - - - - ${dotfiles}/tmux/.tmux.conf"
    "L+ /home/vt/.config/scripts/tmux-sessioniser.sh - - - - ${dotfiles}/tmux/.config/scripts/tmux-sessioniser.sh"
  ];

  environment.systemPackages =
    (with pkgs; [
      bat
      bun
      cargo
      clippy
      curl
      delta
      fd
      fzf
      gcc
      gh
      git
      htop
      jq
      nodejs
      pkg-config
      ripgrep
      rust-analyzer
      rustc
      rustfmt
      stow
      tmux
    ])
    ++ [
      agentPkgs.antigravity-cli
      agentPkgs.pi
    ];

  system.stateVersion = "26.11";
}
