# コンテナとmicroVMの中のjournalが構造を保ったままホストへ届いていて、
# `machine-log`(`nixos/isolate/machine-log.nix`)で読めることを確認します。
# ゲストのjournaldの設定が外れても、評価とブートは通ったまま、
# 静かにホストにログが残らなくなります。
# 障害が起きて読もうとした時に初めて気付くことになります。
{
  lib,
  config,
  startsInTestVm,
  ...
}:
let
  microvms = config.microvm.vms or { };

  # 全てのコンテナとmicroVMに、ログを送る設定が入っていることを評価の結果で確認します。
  # テストVMの中で実際のログを見られるのはテストVMで起動するマシンだけです。
  # 設定は`options.containers`と`options.microvm.vms`のsubmoduleへ足した定義が、
  # 各マシンの定義と合成されることで入るので、
  # 合成が崩れても起動しないマシンでは評価もブートも通ってしまいます。
  # GitHub Actionsのランナのコンテナがちょうど起動しないマシンです。
  #
  # 構成をホストの外に持つコンテナ(`nixos/container/template.nix`)は`config`を持たないので、
  # コンテナが渡した中の構成(`local.guestConfig`)から読みます。
  # このコンテナには`nixos/container/log.nix`が設定を入れられず、
  # 中の構成が自分で書いているので、書き忘れると黙って外れます。
  # 送り先のパスがホストの見せるソケットと一致することは、
  # コンテナを動かすモジュールのassertionが確かめます。
  guestConfigs =
    lib.mapAttrs (_: c: if c.flake == null then c.config else c.local.guestConfig) config.containers
    // lib.mapAttrs (_: vm: vm.config.config) microvms;
  withoutForward = lib.attrNames (
    lib.filterAttrs (
      _: guest: !(guest.services.journald.settings.Journal ? ForwardToSocket)
    ) guestConfigs
  );
  withoutNamespace = lib.filter (
    name: (config.systemd.services."microvm@${name}".serviceConfig.LogNamespace or null) != name
  ) (lib.attrNames microvms);

  # 実際のログは、テストVMでも起動するマシンだけで見ます。
  # microVMは`startsInTestVm`のもの、
  # コンテナは秘密情報が無くてもテストVMで起動するpostgresqlです。
  vmNames = lib.filter startsInTestVm (lib.attrNames microvms);
  startedUnits =
    lib.genAttrs vmNames (name: "microvm@${name}.service")
    // lib.optionalAttrs (config.containers ? postgresql) {
      postgresql = "container@postgresql.service";
    };
  wheelUser = lib.findFirst (
    name:
    let
      user = config.users.users.${name};
    in
    user.isNormalUser && lib.elem "wheel" user.extraGroups
  ) null (lib.attrNames config.users.users);

  allNames = lib.attrNames config.containers ++ lib.attrNames microvms;
in
assert lib.assertMsg (
  withoutForward == [ ]
) "中のjournalをホストへ送る設定が入っていないマシンがあります: ${lib.concatStringsSep ", " withoutForward}";
assert lib.assertMsg (
  withoutNamespace == [ ]
) "コンソールをjournalのnamespaceへ分けていないmicroVMがあります: ${lib.concatStringsSep ", " withoutNamespace}";
if allNames == [ ] then
  null
else
  {
    all_names = allNames;
    started_units = startedUnits;
    wheel_user = wheelUser;
  }
