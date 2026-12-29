/**
  Home Assistantの設定の一部を、実機と同じ版のHome Assistantに読み込ませて確かめるコマンドを作る関数。

  書き間違えても評価とビルドは通り、Home Assistantもログに書くだけで動き続けるので、
  実際に読み込ませて動きを見る。

  テストVMには機器もクラウドのアカウントも無いので、
  動いているコンテナのHome Assistantは使わずに、
  同じパッケージを別に起動して、エンティティの状態を書き込む。
  起動する部分は`script/home_assistant_harness.py`が受け持つ。
*/
{
  lib,
  pkgs,
  config,
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  # `template`には、赤外線の照明のように組になっていないエンティティもある。
  isSwitchbotFallback = entity: lib.hasPrefix "switchbot_fallback_" entity.unique_id;
in
{
  /**
    `switchbot-fallback.nix`でまとめたエンティティのIDから、元の2つのエンティティのIDへの対応。
  */
  switchbotSources = lib.listToAttrs (
    lib.concatMap (
      block:
      map (
        entity:
        lib.nameValuePair entity.default_entity_id (
          lib.match ".*has_value\\('([^']+)'\\) or has_value\\('([^']+)'\\).*" entity.availability
        )
      ) (lib.filter isSwitchbotFallback (lib.concatLists (lib.attrValues block)))
    ) hass.config.template
  );

  /**
    引数:
      - `name`: `script/`の中の`<name>.probe.py`を動かす
      - `component`: 読み込む統合。依存するPythonのパッケージを環境に入れる
      - `extraPackages`: それ以外に環境へ入れるPythonのパッケージ
      - `arguments`: `<name>.probe.py`の`main`へ渡す引数
  */
  command =
    {
      name,
      component,
      extraPackages ? _: [ ],
      arguments,
    }:
    let
      python = hass.finalPackage.python3Packages.python.withPackages (
        ps:
        [ (ps.toPythonModule hass.finalPackage) ]
        ++ hass.finalPackage.getPackages component ps
        ++ extraPackages ps
      );
      # Pythonは動かしたファイルの実体のあるディレクトリから`import`を探すので、
      # シンボリックリンクで並べずに、同じディレクトリへ写す。
      scripts = lib.fileset.toSource {
        root = ./script;
        fileset = lib.fileset.unions [
          (./script + "/${name}.probe.py")
          ./script/home_assistant_harness.py
        ];
      };
      argumentsFile = pkgs.writeText "${name}.json" (builtins.toJSON arguments);
    in
    "${lib.getExe' python "python3"} ${scripts}/${name}.probe.py ${argumentsFile}";
}
