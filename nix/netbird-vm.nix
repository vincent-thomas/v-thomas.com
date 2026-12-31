{
  config,
  pkgs,
  ...
}:
let
  netbirdDomain = "netbird.h.v-thomas.com";
in
{
  imports = [
    ./common/gce-nixos.nix
  ];

  networking.hostName = "netbird-vm";

  # Prevent dhcpcd from assigning IPv4LL (169.254.0.0/16) to Podman veth interfaces,
  # which would hijack routes to the GCE metadata/DNS server (169.254.169.254).
  networking.dhcpcd = {
    denyInterfaces = [
      "veth*"
      "podman*"
      "cni*"
    ];
    extraConfig = "noipv4ll";
  };

  # 2 GB disk swap ensures nixos-rebuild switch never OOMs on 1 GB RAM e2-micro.
  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 2048;
    }
  ];

  nix.gc.options = "--delete-older-than 7d";

  networking.firewall = {
    allowedTCPPorts = [
      80
      443
    ];
    allowedUDPPorts = [ 3478 ];
  };

  sops = {
    defaultSopsFile = ./secrets/netbird-vm.yaml;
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

      if [ "$(printf '%s' "$status_json" | jq -r '.setup_required')" != "true" ]; then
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

      pat="$(curl -fsSL -X POST "$api/setup" \
        -H "Content-Type: application/json" \
        -d "$payload" | jq -r '.personal_access_token // empty')"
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
      curl_retry=(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors)
      project="$("''${curl_retry[@]}" -H 'Metadata-Flavor: Google' "$meta/project/project-id")"
      token="$("''${curl_retry[@]}" -H 'Metadata-Flavor: Google' "$meta/instance/service-accounts/default/token" | jq -r .access_token)"
      pat_b64="$(printf '%s' "$pat" | base64 -w0)"
      "''${curl_retry[@]}" \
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
}
