# コンテナとmicroVMの中のjournalが構造を保ったままホストへ届いていて、
# `machine-log`(`nixos/native-linux/machine-log.nix`)で読めることを確認します。
# ゲストのjournaldの設定が外れても、評価とブートは通ったまま、
# ホストにログが残らない状態へ静かに戻ります。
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
  # GitHub ActionsのランナのVMがちょうど起動しないマシンです。
  #
  # 以下を見ます。
  #
  # - 全てのコンテナとmicroVMの中で、journaldがソケットへ送る設定になっていること
  # - 全てのmicroVMのホスト側のユニットが、VMと同じ名前のjournalのnamespaceへコンソールを出すこと
  guestConfigs =
    lib.mapAttrs (_: c: c.config) config.containers // lib.mapAttrs (_: vm: vm.config.config) microvms;
  withoutForward = lib.attrNames (
    lib.filterAttrs (
      _: guest: !(lib.hasInfix "ForwardToSocket=" guest.services.journald.extraConfig)
    ) guestConfigs
  );
  withoutNamespace = lib.filter (
    name: (config.systemd.services."microvm@${name}".serviceConfig.LogNamespace or null) != name
  ) (lib.attrNames microvms);

  # 中のsystemdのログが、フィールドで絞り込める形で届いていることを見ます。
  # `journalctl`は何も無い時に`-- No entries --`を標準出力へ出すので、`--quiet`で消します。
  # コンソールの1行として入っていた頃は`_PID`や`SYSLOG_IDENTIFIER`が残らず、
  # この絞り込みでは何も出ませんでした。
  #
  # テストVMでも起動するマシンだけを見ます。
  # microVMは`startsInTestVm`のもの、
  # コンテナは秘密情報が無くてもテストVMで起動するpostgresqlです。
  # 他のトピックがマシンの起動を待った後に走ることには頼らず、
  # ログを見る前にここでマシンのユニットの起動を待ちます。
  # 起動に失敗した時は`wait_for_unit`がその時点で落ちるので、
  # ログが現れるのをタイムアウトまで待ち続けずに済みます。
  #
  # `wheel`のユーザがsudo無しで読めることも見ます。
  # 読めるのは、tmpfilesがマシンごとのディレクトリへACLを付けて、
  # 受け手が作るファイルがそのディレクトリの既定のACLを引き継ぐからです。
  # どちらかが崩れても評価とブートは通ったまま、黙って読めなくなります。
  vmNames = lib.filter startsInTestVm (lib.attrNames microvms);
  startedMachines =
    map (name: {
      inherit name;
      unit = "microvm@${name}.service";
    }) vmNames
    ++ lib.optional (config.containers ? postgresql) {
      name = "postgresql";
      unit = "container@postgresql.service";
    };
  wheelUser = lib.findFirst (
    name:
    let
      user = config.users.users.${name};
    in
    user.isNormalUser && lib.elem "wheel" user.extraGroups
  ) null (lib.attrNames config.users.users);

  # 起動しないマシンも含めた全てのマシンの名前です。
  # 引数無しの一覧がこの名前を1行ずつ出すことを見て、
  # このホストのマシンがコマンドへ渡っていることを確かめます。
  # コマンド自体の分岐は、パッケージのテスト(`pkgs/machine-log`)で見ています。
  allNames = lib.attrNames config.containers ++ lib.attrNames microvms;
in
assert lib.assertMsg (
  withoutForward == [ ]
) "中のjournalをホストへ送る設定が入っていないマシンがあります: ${lib.concatStringsSep ", " withoutForward}";
assert lib.assertMsg (
  withoutNamespace == [ ]
) "コンソールをjournalのnamespaceへ分けていないmicroVMがあります: ${lib.concatStringsSep ", " withoutNamespace}";
lib.optionalString (allNames != [ ]) # python
  ''
    machine_log_list = machine.succeed("machine-log").splitlines()
    assert sorted(machine_log_list) == sorted(${builtins.toJSON allNames}), machine_log_list
  ''
+ lib.concatMapStrings (
  m: # python
  ''
    machine.wait_for_unit("${m.unit}")
    machine.wait_until_succeeds(
        "machine-log ${m.name} --no-pager --quiet --output=cat _PID=1 SYSLOG_IDENTIFIER=systemd"
        " | grep -q ."
    )
  ''
  +
    lib.optionalString (wheelUser != null) # python
      ''
        machine.succeed(
            "runuser -u ${wheelUser} -- machine-log ${m.name} --no-pager --quiet --output=cat _PID=1"
            " | grep -q ."
        )
      ''
) startedMachines
