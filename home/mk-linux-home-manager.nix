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
  # 人が直接操作するクライアントPCとしてGUIの設定も読み込むか。
  isClient,
  # ストレージが小さいので、クロージャの大きな開発ツールを入れずにリポジトリのdevShellに任せるか。
  isSmallStorage,
}:
inputs.home-manager.lib.homeManagerConfiguration {
  pkgs = importPkgsStable system;
  extraSpecialArgs = {
    inherit (localLib) importDirModules;
    inherit
      localLib
      inputs
      isClient
      isSmallStorage
      ;
    pkgs-unstable = importPkgsUnstable system;
    isTermux = false;
    isWSL = false;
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
