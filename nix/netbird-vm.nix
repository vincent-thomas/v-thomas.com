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

  # Prevent dhcpcd from assigning IPv4LL (169.254.0.0/16) to Podman veth interfaces,
  # which would hijack routes to the GCE metadata server (169.254.169.254).
  networking.dhcpcd = {
    denyInterfaces = [
      "veth*"
      "podman*"
      "cni*"
    ];
    extraConfig = "noipv4ll";
  };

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
    MaxStartups = "30:50:100";
    # Enable GCP OS Login SSH certificates (used by gcloud for service accounts / WIF in CI).
    TrustedUserCAKeys = "/etc/ssh/oslogin_trustedca.pub";
    AuthorizedPrincipalsCommand = "/etc/ssh/authorized_principals_command_google_oslogin %u %k";
    AuthorizedPrincipalsCommandUser = "root";
  };

  # Keep google-guest-agent out of the OOM killer's path on 1 GB RAM e2-micro
  # so /etc/ssh/oslogin_trustedca.pub never stalls sshd certificate auth.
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
    defaultSopsFile = ./secrets/netbird-vm.yaml;
    useSystemdActivation = true;
    age = {
      keyFile = "/run/sops-age-key/key.txt";
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
    secrets = {
      netbird_admin_email = { };
      netbird_admin_password = { };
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
        environment = {
          NB_SETUP_PAT_ENABLED = "true";
        };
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

  # Unattended first-boot bootstrap: initialize the embedded IdP owner account and
  # 365-day PAT over localhost BEFORE Caddy exposes port 443, delete the built-in
  # allow-all Default policy, and push the PAT to GCP Secret Manager (netbird-admin-pat).
  systemd.services.netbird-bootstrap = {
    description = "Bootstrap self-hosted NetBird admin user and PAT";
    after = [
      "network-online.target"
      "sops-install-secrets.service"
      "podman-netbird-server.service"
    ];
    wants = [ "network-online.target" ];
    requires = [
      "sops-install-secrets.service"
      "podman-netbird-server.service"
    ];
    before = [ "caddy.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = with pkgs; [
      coreutils
      curl
      jq
    ];
    script = ''
      set -euo pipefail
      api="http://127.0.0.1:8081/api"

      ready=0
      for _ in $(seq 1 60); do
        if status_json="$(curl -fsSL "$api/instance" 2>/dev/null)"; then
          ready=1
          break
        fi
        sleep 2
      done
      if [ "$ready" -ne 1 ]; then
        echo "Timed out waiting for netbird-server API on 127.0.0.1:8081" >&2
        exit 1
      fi

      setup_required="$(printf '%s' "$status_json" | jq -r '.setup_required')"
      if [ "$setup_required" != "true" ]; then
        echo "NetBird instance already initialized; skipping bootstrap."
        exit 0
      fi

      email="$(tr -d '\r\n' < ${config.sops.secrets.netbird_admin_email.path})"
      password="$(tr -d '\r\n' < ${config.sops.secrets.netbird_admin_password.path})"
      payload="$(jq -n \
        --arg email "$email" \
        --arg password "$password" \
        --arg name "Vincent Thomas" \
        '{email: $email, password: $password, name: $name, create_pat: true, pat_expire_in: 365}')"

      setup_resp="$(curl -fsSL -X POST "$api/setup" \
        -H "Content-Type: application/json" \
        -d "$payload")"
      pat="$(printf '%s' "$setup_resp" | jq -r '.personal_access_token // empty')"
      if [ -z "$pat" ]; then
        echo "NetBird /api/setup did not return personal_access_token" >&2
        exit 1
      fi

      # Delete NetBird's built-in All->All Default policy so the network starts deny-by-default.
      default_policy_id="$(curl -fsSL -H "Authorization: Token $pat" "$api/policies" \
        | jq -r '.[] | select(.name == "Default") | .id' | head -n 1)"
      if [ -n "$default_policy_id" ]; then
        curl -fsSL -X DELETE -H "Authorization: Token $pat" "$api/policies/$default_policy_id" >/dev/null
      fi

      # Publish the PAT to GCP Secret Manager for keyless Terraform / CI management.
      meta="http://169.254.169.254/computeMetadata/v1"
      project="$(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H 'Metadata-Flavor: Google' "$meta/project/project-id")"
      token="$(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -H 'Metadata-Flavor: Google' "$meta/instance/service-accounts/default/token" | jq -r .access_token)"
      pat_b64="$(printf '%s' "$pat" | base64 -w0)"
      curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors \
        -X POST \
        -H "Authorization: Bearer $token" \
        -H "Content-Type: application/json" \
        -d "$(jq -n --arg data "$pat_b64" '{payload: {data: $data}}')" \
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/netbird-admin-pat:addVersion" >/dev/null

      echo "NetBird bootstrap complete and PAT published to Secret Manager."
    '';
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

  systemd.services.caddy.after = [ "netbird-bootstrap.service" ];

  environment.systemPackages = with pkgs; [
    curl
    jq
    vim
  ];

  system.stateVersion = "26.11";
}
