{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  netbirdDomain = "netbird.h.v-thomas.com";
in
{
  imports = [
    "${modulesPath}/virtualisation/google-compute-config.nix"
  ];

  networking.hostName = "netbird-vm";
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
      configurationLimit = lib.mkForce 3;
    };
  };

  zramSwap.enable = true;

  # 2 GB disk swap ensures nixos-rebuild switch never OOMs on 1 GB RAM e2-micro.
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 2048;
    }
  ];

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
      options = "--delete-older-than 7d";
    };
  };

  networking.firewall = {
    enable = lib.mkForce true;
    allowedTCPPorts = [
      22
      80
      443
    ];
    allowedUDPPorts = [ 3478 ];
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

  sops = {
    defaultSopsFile = ./secrets/netbird-vm.yaml;
    useSystemdActivation = true;
    age = {
      keyFile = "/run/sops-age-key/key.txt";
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
    secrets = {
      netbird_relay_auth_secret = { };
      netbird_session_cookie_encryption_key = { };
      netbird_store_encryption_key = { };
    };
    templates."netbird-config.yaml" = {
      mode = "0600";
      restartUnits = [ "podman-netbird-server.service" ];
      content = ''
        server:
          listenAddress: "127.0.0.1:8081"
          exposedAddress: "https://${netbirdDomain}:443"
          stunPorts:
            - 3478
          metricsPort: 9090
          healthcheckAddress: "127.0.0.1:9000"
          logLevel: "info"
          logFile: "console"
          authSecret: "${config.sops.placeholder.netbird_relay_auth_secret}"
          dataDir: "/var/lib/netbird"

          auth:
            issuer: "https://${netbirdDomain}/oauth2"
            signKeyRefreshEnabled: true
            sessionCookieEncryptionKey: "${config.sops.placeholder.netbird_session_cookie_encryption_key}"
            dashboardRedirectURIs:
              - "https://${netbirdDomain}/nb-auth"
              - "https://${netbirdDomain}/nb-silent-auth"
            cliRedirectURIs:
              - "http://localhost:53000/"

          reverseProxy:
            trustedHTTPProxies:
              - "127.0.0.1/32"
              - "::1/128"

          store:
            engine: "sqlite"
            encryptionKey: "${config.sops.placeholder.netbird_store_encryption_key}"
      '';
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
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/netbird-vm-sops-age-key/versions/latest:access" \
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

  systemd.tmpfiles.rules = [
    "d /var/lib/netbird 0700 root root -"
  ];

  virtualisation.podman.enable = true;

  virtualisation.oci-containers = {
    backend = "podman";
    containers = {
      netbird-server = {
        image = "docker.io/netbirdio/netbird-server:0.86.1";
        cmd = [
          "--config"
          "/etc/netbird/config.yaml"
        ];
        extraOptions = [ "--network=host" ];
        volumes = [
          "/var/lib/netbird:/var/lib/netbird"
          "${config.sops.templates."netbird-config.yaml".path}:/etc/netbird/config.yaml:ro"
        ];
      };

      netbird-dashboard = {
        image = "docker.io/netbirdio/dashboard:v2.104.0";
        ports = [ "127.0.0.1:8080:80" ];
        environment = {
          NETBIRD_MGMT_API_ENDPOINT = "https://${netbirdDomain}";
          NETBIRD_MGMT_GRPC_API_ENDPOINT = "https://${netbirdDomain}";
          AUTH_AUDIENCE = "netbird-dashboard";
          AUTH_CLIENT_ID = "netbird-dashboard";
          AUTH_CLIENT_SECRET = "";
          AUTH_AUTHORITY = "https://${netbirdDomain}/oauth2";
          USE_AUTH0 = "false";
          AUTH_SUPPORTED_SCOPES = "openid profile email groups";
          AUTH_REDIRECT_URI = "/nb-auth";
          AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
          NGINX_SSL_PORT = "443";
          LETSENCRYPT_DOMAIN = "none";
        };
      };
    };
  };

  systemd.services.podman-netbird-server = {
    after = [ "sops-install-secrets.service" ];
    requires = [ "sops-install-secrets.service" ];
  };

  services.caddy = {
    enable = true;
    virtualHosts.${netbirdDomain}.extraConfig = ''
      @grpc header Content-Type application/grpc*
      reverse_proxy @grpc h2c://127.0.0.1:8081

      @backend path /relay* /ws-proxy/* /api/* /oauth2/*
      reverse_proxy @backend 127.0.0.1:8081

      reverse_proxy /* 127.0.0.1:8080
    '';
  };

  environment.systemPackages = with pkgs; [
    curl
    jq
    vim
  ];

  system.stateVersion = "26.11";
}
