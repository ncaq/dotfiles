{
  lib,
  importPkgsStable,
  importPkgsUnstable,
  localLib,
  inputs,
  keyHolderModule,
}:
{
  system,
  hostName,
  hostInfo,
}:
let
  isWSL = hostInfo.${hostName}.wsl or false;
  isClient = hostInfo.${hostName}.client or false;
  isContainer = hostInfo.${hostName}.container or false;
  specialArgs = {
    # 使う箇所が多いものは、`localLib`から取り出して単独の引数としても配る。
    inherit (localLib) importDirModules hardening;
    inherit
      localLib
      inputs

      hostName
      hostInfo
      ;
    username = "ncaq";
    pkgs-unstable = importPkgsUnstable system;
  };
  modules = [
    # 共有のpkgsインスタンスをNixOSに渡し、
    # ホストごとにnixpkgs全体を再評価することによるメモリ重複を防ぐ。
    # `nixpkgs.overlays`は`appendOverlays`で後から追加されるため、
    # CPU最適化overlayなどホスト固有のoverlayも効く。
    { nixpkgs.pkgs = importPkgsStable system; }
    inputs.disko.nixosModules.default
    inputs.sops-nix.nixosModules.sops
    keyHolderModule
    ./configuration.nix
    ./host/${hostName}.nix
    inputs.home-manager.nixosModules.home-manager
    (
      { config, ... }:
      {
        home-manager = {
          useGlobalPkgs = true;
          useUserPackages = true;
          # ユーザ名はhome-managerのモジュールが`home.username`として決めるので、
          # 別の経路で読めないように渡しません。
          extraSpecialArgs = removeAttrs specialArgs [ "username" ] // {
            inherit isWSL isClient;
            isTermux = false;
            # `hardware`層を読み込んだかは`hostInfo`に書いていないので、構成から取ります。
            # home-managerの`imports`の条件に使うので、`osConfig`ではなく`specialArgs`で渡します。
            hasHardware = config.local.hardware;
          };
          sharedModules = [
            inputs.sops-nix.homeManagerModules.sops
            keyHolderModule
          ];
          users.${specialArgs.username} = import ../home;
        };
      }
    )
  ];
in
{
  nixosSystem = lib.nixosSystem {
    inherit modules specialArgs system;
  };
  inherit
    modules
    specialArgs
    system
    isWSL
    isContainer
    ;
}
