/**
  ホストごとにNixOSの構成をVMでブートして、実際に動くかを確かめるテスト。

  型: { lib, localLib, importPkgsStable, importDirModules, hostDefs } -> AttrSet Derivation

  構成:
    `vm/`はテストVMで動かないものを無効化したりモックにしたりするNixOSのモジュール。
    `script/`はブートした後にテストVMの中で確かめることを、トピックごとに分けたもの。
    トピックは、同じ名前の`.nix`と`.py`の組で書く。
    `.py`は、テストVMの中で確かめる`test`関数を定義する。
    書き方は`lib/nixos-test-script.nix`に書いている。
    `.nix`は`{ lib, pkgs, config, startsInTestVm }`を受け取り、
    `test`へ渡す引数の属性集合を返す。
    `machine`はここで渡すので、返すのはNixの値だけでよい。
    `config`はテストVMではなく実機の構成で、確かめる対象をそこから集める。
    実機の構成を評価した結果だけで決まるものは、Pythonにせずに`.nix`の`assert`で確かめる。
    そのホストに確かめる対象が無い時と、`assert`だけで確かめ終わる時は、`null`を返す。
    `assert`だけのトピックは`.py`を持たない。
    どちらもファイルを足すだけで全ホストのテストに加わる。

    トピックの`test`は、トピックの名前の`subtest`の中で呼ぶ。
    ログにトピックの名前と所要時間が出る。

  なぜトピックごとにVMを分けないか:
    1回のテストの時間の大半はブートで、ブートした後の確認は全部で十数秒しかかからない。
    トピックごとにVMを分けてもブートの回数が増えるだけになる。
    ホストごとのテストは別のderivationなので、ホスト同士は並列に走る。
*/
{
  lib,
  localLib,
  importPkgsStable,
  importDirModules,
  hostDefs,
}:
let
  inherit (localLib) nixosTestScript;

  scripts = importDirModules ./script;

  renderTopic =
    topic:
    nixosTestScript.fromFile (./script + "/${topic.name}.py") {
      symbols = [ "machine" ];
      inherit (topic) args;
      subtest = topic.name;
    };
in
lib.mapAttrs
  (
    name: hostDef:
    let
      pkgs = importPkgsStable hostDef.system;
      inherit (hostDef.nixosSystem) config;
      # 秘密情報が無いと起動できないユニット。
      # テストVMの構成ではなく実機の構成から集めるので、
      # テストVMの構成がこの結果に依存しても評価は循環しない。
      secretDependents = import ./secret-dependents.nix { inherit lib config; };
      # tailnetに繋がらないと意味の無いユニット。
      # 集め方は秘密情報と同じく実機の構成からで、`tailscale-dependents.nix`に書いている。
      tailscaleDependents = import ./tailscale-dependents.nix { inherit lib config; };
      disabledUnits = lib.unique (secretDependents.disabled ++ tailscaleDependents.disabled);
      args = {
        inherit lib pkgs config;
        # テストVMでも起動するmicroVMかどうか。
        startsInTestVm =
          vmName:
          !lib.elem "microvm@${vmName}.service" (
            secretDependents.unstartable ++ tailscaleDependents.unstartable
          );
      };
      topics = lib.filter (topic: topic.args != null) (
        map (path: {
          name = lib.removeSuffix ".nix" (baseNameOf path);
          args = import path args;
        }) scripts
      );
    in
    pkgs.testers.runNixOSTest {
      name = "test-nixos-boot-${name}";
      node = {
        # `runNixOSTest`が追加する`nixpkgs`の読み込み専用設定を無効化します。
        # `hardware-configuration.nix`が存在する時、
        # `nixpkgs.hostPlatform`を設定しているので、
        # 読み込み専用にされた`nixpkgs`オプションへの設定がエラーになります。
        # 基本的にモジュール単位のテスト機構であり、
        # 全体のブートを想定していないゆえの挙動でしょう。
        # 自動生成ファイルである`hardware-configuration.nix`を編集したくないため、
        # 上書きを有効にしてしまいます。
        # ブートのテストの場合ではあまり問題にならないはずです。
        pkgsReadOnly = false;
        inherit (hostDef) specialArgs;
      };
      nodes.machine = {
        imports = hostDef.modules ++ [ ./vm ];
        # テストVMには秘密情報が無く、tailnetの認証もできないので、
        # 秘密情報を読むユニットと、Tailscaleに推移的に依存するユニットを無効化する。
        # 残しても同じ理由で失敗するか待ち続けるだけで、何も確かめられない。
        # 無効化したユニットを必要とするユニットは、systemdが起動の対象から外す。
        # 対象の集め方は`secret-dependents.nix`と`tailscale-dependents.nix`に書いている。
        # ユニットの種類を問わずに無効化できるように、`systemd.services`などではなく`systemd.units`へ書く。
        systemd.units = lib.genAttrs disabledUnits (_: {
          enable = lib.mkForce false;
        });
      };
      testScript = lib.concatStringsSep "\n\n" (
        [ (nixosTestScript.fromFile ./boot.py { symbols = [ "machine" ]; }) ] ++ map renderTopic topics
      );
    }
  )
  # WSL2のホストと、NixOS Containerのゲストとして動くホストは、VMでブートできないので外す。
  # 構成の`wsl.enable`などではなく静的な`isWSL`と`isContainer`で絞るので、
  # テストの名前を数えるだけで全ホストの構成を評価することはない。
  (lib.filterAttrs (_: def: !def.isWSL && !def.isContainer) hostDefs)
