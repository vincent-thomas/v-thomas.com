{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rex.url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents.url = "github:numtide/llm-agents.nix";
    dotfiles = {
      url = "github:vincent-thomas/dotfiles";
      flake = false;
    };
  };

  outputs =
    {
      nixpkgs,
      disko,
      rex,
      sops-nix,
      llm-agents,
      dotfiles,
      ...
    }:
    let
      system = "x86_64-linux";
      infraConfig = builtins.fromJSON (builtins.readFile ./infra/config.json);
      netbirdDomain = infraConfig.netbird_domain;
      rexPort = infraConfig.rex_port;
    in
    {
      nixosConfigurations.nixos-vm = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit dotfiles llm-agents netbirdDomain rexPort; };
        modules = [
          disko.nixosModules.disko
          rex.nixosModules.default
          sops-nix.nixosModules.sops
          ./nix/nixos-vm.nix
        ];
      };

      nixosConfigurations.netbird-vm = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit netbirdDomain; };
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          ./nix/netbird-vm.nix
        ];
      };

      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt;
    };
}
