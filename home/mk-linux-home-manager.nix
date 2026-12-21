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
  # 普通はユーザ名から決まりますが、
  # MuseのVMのようにユーザ名とホームディレクトリが対応しない環境では渡します。
  homeDirectory ? "/home/${username}",
  # NixOSの外で使うのは主に人が直接操作するクライアントPCなので、既定ではGUIの設定も読み込みます。
  # ヘッドレスな環境の構成では`false`にします。
  isClient ? true,
  # その環境だけに要る設定のモジュール。
  modules ? [ ],
}:
inputs.home-manager.lib.homeManagerConfiguration {
  pkgs = importPkgsStable system;
  extraSpecialArgs = {
    inherit (localLib) importDirModules;
    inherit localLib inputs isClient;
    pkgs-unstable = importPkgsUnstable system;
    isTermux = false;
    isWSL = false;
    # NixOSの`hardware`層が無いので、実機を前提にするものは読み込みません。
    hasHardware = false;
  };
  modules = [
    inputs.sops-nix.homeManagerModules.sops
    # holderの名前は書かないので`null`になり、鍵を持たないものとして扱う(`key/holder-module.nix`)。
    keyHolderModule
    # スタンドアロンではOSのユーザから決めてくれるモジュールが無いので、ここで決める。
    {
      home = {
        inherit username homeDirectory;
      };
    }
    ./.
  ]
  ++ modules;
}
