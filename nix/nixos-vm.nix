{
  config,
  dotfiles,
  lib,
  llm-agents,
  netbirdDomain,
  pkgs,
  ...
}:
let
  agentPkgs = llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  fetchGcpSecret = import ./common/fetch-gcp-secret.nix { inherit pkgs; };
  rexPort = 7297;
  netbirdConfigTrigger = [
    config.environment.etc."netbird/config.d/50-nixos.json".source
  ];
in
{
  imports = [
    ./common/gce-nixos.nix
  ];

  networking.hostName = "nixos-vm";
  boot.kernelModules = [ "kvm-intel" ];

  nix.settings = {
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys = [
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    ];
  };

  networking.firewall = {
    interfaces.wt0.allowedTCPPorts = [ rexPort ];
    checkReversePath = "loose";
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
    secrets.github_ssh_key = {
      path = "/home/vt/.ssh/github";
      owner = "vt";
      group = "users";
      mode = "0600";
    };
  };

  programs.zsh.enable = true;

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };

  users.users.vt = {
    linger = true;
    shell = pkgs.zsh;
    extraGroups = [ "kvm" ];
  };

  services.netbird = {
    enable = true;
    ui.enable = false;
    clients.default = {
      environment.NB_MANAGEMENT_URL = "https://${netbirdDomain}";
      config.ManagementURL = {
        Scheme = "https";
        Host = "${netbirdDomain}:443";
      };
      login = {
        enable = true;
        setupKeyFile = "/run/netbird-setup-key/key";
        systemdDependencies = [ "netbird-setup-key.service" ];
      };
    };
  };

  # Restart NetBird, refresh the setup key, and re-enroll whenever ManagementURL changes.
  systemd.services.netbird.restartTriggers = netbirdConfigTrigger;
  systemd.services.netbird-setup-key = {
    description = "Fetch NetBird setup key from GCP Secret Manager";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    restartTriggers = netbirdConfigTrigger;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "netbird-setup-key";
      RuntimeDirectoryMode = "0700";
      ExecStart = "${lib.getExe fetchGcpSecret} netbird-setup-key /run/netbird-setup-key/key true";
    };
  };
  systemd.services.netbird-login = {
    wantedBy = [ "multi-user.target" ];
    restartTriggers = netbirdConfigTrigger;
  };

  services.rex = {
    enable = true;
    user = "vt";
    group = "users";
    extraListen = [ "0.0.0.0:${toString rexPort}" ];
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
}
