{ pkgs }:
pkgs.writeShellApplication {
  name = "fetch-gcp-secret";
  runtimeInputs = with pkgs; [
    coreutils
    curl
    jq
  ];
  text = ''
    secret_name="$1"
    dest_path="$2"
    strip_newlines="''${3:-false}"

    meta="http://169.254.169.254/computeMetadata/v1"
    curl_retry=(curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors)

    project="$("''${curl_retry[@]}" -H 'Metadata-Flavor: Google' "$meta/project/project-id")"
    token="$("''${curl_retry[@]}" -H 'Metadata-Flavor: Google' "$meta/instance/service-accounts/default/token" | jq -r .access_token)"

    umask 077
    if [ "$strip_newlines" = "true" ]; then
      "''${curl_retry[@]}" -H "Authorization: Bearer $token" \
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/$secret_name/versions/latest:access" \
        | jq -r .payload.data | base64 -d | tr -d '\r\n' > "$dest_path"
    else
      "''${curl_retry[@]}" -H "Authorization: Bearer $token" \
        "https://secretmanager.googleapis.com/v1/projects/$project/secrets/$secret_name/versions/latest:access" \
        | jq -r .payload.data | base64 -d > "$dest_path"
    fi
  '';
}
