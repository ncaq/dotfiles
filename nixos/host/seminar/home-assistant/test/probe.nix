/**
  Home Assistantの設定の一部を、実機と同じ版のHome Assistantに読み込ませて確かめるテストを作る関数。

  書き間違えても評価とビルドは通り、Home Assistantもログに書くだけで動き続けるので、
  実際に読み込ませて動きを見る。

  機器もクラウドのアカウントも無いので、
  コンテナの中のHome Assistantは使わずに、
  同じパッケージをビルドの中で直に起動して、エンティティの状態を書き込む。
  起動する部分は`home_assistant_harness.py`が受け持つ。
*/
{
  lib,
  runCommand,
  seminar,
}:
let
  hass = seminar.config.containers.hass.config.services.home-assistant;
  # `template`には、赤外線の照明のように組になっていないエンティティもある。
  isSwitchbotFallback = entity: lib.hasPrefix "switchbot_fallback_" entity.unique_id;
in
{
  inherit hass;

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
    `<name>.probe.py`が成功で終わることを確かめるderivationを返す。

    引数:
      - `name`: このディレクトリの`<name>.probe.py`を動かす
      - `component`: 読み込む統合。依存するPythonのパッケージを環境に入れる
      - `extraPackages`: それ以外に環境へ入れるPythonのパッケージ
      - `arguments`: `<name>.probe.py`の`main`へ渡す引数
      - `rejectErrorLog`: `ERROR`を含むログが出たら失敗にする。
        `<name>.probe.py`が、ログのレベルを出すように設定しておく
  */
  check =
    {
      name,
      component,
      extraPackages ? _: [ ],
      arguments,
      rejectErrorLog ? false,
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
        root = ./.;
        fileset = lib.fileset.unions [
          (./. + "/${name}.probe.py")
          ./home_assistant_harness.py
        ];
      };
    in
    runCommand "home-assistant-${name}"
      {
        arguments = builtins.toJSON arguments;
        passAsFile = [ "arguments" ];
      }
      ''
        ${lib.getExe' python "python3"} ${scripts}/${name}.probe.py "$argumentsPath" 2>&1 | tee "$out"
        ${lib.optionalString rejectErrorLog ''
          if grep --quiet ERROR "$out"; then
            echo "Home Assistantがエラーをログに書いています" >&2
            exit 1
          fi
        ''}
      '';
}
