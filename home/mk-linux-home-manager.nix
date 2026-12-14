{
  importPkgsStable,
  importPkgsUnstable,
  localLib,
  inputs,
  keyHolderModule,
}:
{
  system,
  username,
}:
inputs.home-manager.lib.homeManagerConfiguration {
  pkgs = importPkgsStable system;
  extraSpecialArgs = {
    inherit (localLib) importDirModules;
    inherit localLib inputs;
    pkgs-unstable = importPkgsUnstable system;
    isTermux = false;
    isWSL = false;
    # NixOSの外で使うのは人が直接操作するクライアントPCなので、GUIの設定も読み込む。
    isClient = true;
  };
  modules = [
    inputs.sops-nix.homeManagerModules.sops
    # holderの名前は書かないので`null`になり、鍵を持たないものとして扱う(`key/holder-module.nix`)。
    keyHolderModule
    # スタンドアロンではOSのユーザから決めてくれるモジュールが無いので、ここで決める。
    {
      home = {
        inherit username;
        homeDirectory = "/home/${username}";
      };
    }
    ./.
  ];
}
