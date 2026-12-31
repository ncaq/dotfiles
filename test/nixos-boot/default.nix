/**
  ホストごとにNixOSの構成をVMでブートして、実際に動くかを確かめるテスト。

  型: { lib, localLib, importPkgsStable, importDirModules, hostDefs } -> AttrSet Derivation

  トピック:
    `script/`のトピックは、同じ名前の`.nix`と`.py`の組で書く。
    `.nix`は`{ lib, pkgs, config, startedContainers, startedMicrovms }`を受け取り、
    `.py`の`test`へ渡す引数の属性集合を返す。
    `machine`はここで渡すので、返すのはNixの値だけでよい。
    `config`はテストVMではなく実機の構成で、確かめる対象をそこから集める。
    そのホストに確かめる対象が無い時は`null`を返す。
    ファイルを足すだけで全ホストのテストに加わる。
    足す前に、ブートしなくても確かめられないかを`test/README.md`で確かめる。

    確かめる対象があるかは守りたいもの(コンテナを持つホストなど)で決めて、
    守り方(マウントやテーブルの宣言など)には連動させない。
    守り方の設定は直接参照するか`assert`で確かめて、
    宣言が消えた時に検査ごと消えずに評価で止まるようにする。

  なぜトピックごとにVMを分けないか:
    1回のテストの時間の大半はブートで、ブートした後の確認は全部で数秒しかかからない。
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

  # トピックの名前の`subtest`の中で呼ぶので、ログにトピックの名前と所要時間が出る。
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
      # テストVMの構成ではなく実機の構成から集めるので、
      # テストVMの構成がこの結果に依存しても評価は循環しない。
      secretDependents = import ./secret-dependents.nix { inherit lib config; };
      tailscaleDependents = import ./tailscale-dependents.nix { inherit lib config; };
      gpuDependents = import ./gpu-dependents.nix { inherit lib config; };
      dependents = [
        secretDependents
        tailscaleDependents
        gpuDependents
      ];
      disabledUnits = lib.unique (lib.concatMap (d: d.disabled) dependents);
      # マシンの名前からユニットへの対応のうち、テストVMでも起動するものだけにする。
      startedUnits = lib.filterAttrs (
        _: unit: !lib.elem unit (lib.concatMap (d: d.unstartable) dependents)
      );
      args = {
        inherit lib pkgs config;
        # `autoStart`でないコンテナは、socketへの接続で起動する。
        startedContainers = startedUnits (
          lib.mapAttrs (name: _: "container@${name}.service") (
            lib.filterAttrs (_: container: container.autoStart) config.containers
          )
        );
        startedMicrovms = startedUnits (
          lib.mapAttrs (name: _: "microvm@${name}.service") (config.microvm.vms or { })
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
        # `runNixOSTest`は`nixpkgs`のオプションを読み込み専用にするが、
        # 生成された`hardware-configuration.nix`が`nixpkgs.hostPlatform`を設定しているのでエラーになる。
        # 生成されたファイルは編集したくないので、読み込み専用を外す。
        # 外すとテストの評価が少し遅くなるが、ブートのテストではあまり問題にならない。
        pkgsReadOnly = false;
        inherit (hostDef) specialArgs;
      };
      nodes.machine = {
        imports = hostDef.modules ++ [ ./vm ];
        # テストVMはホストの`fileSystems`を丸ごと差し替えるので、そのままでは実機と違うマウントになる。
        # ディレクトリを`nosuid`などにするために自分自身へ重ねるbind mountは、
        # 他のファイルシステムに依らずに作れるので、実機と同じものを渡す。
        virtualisation.fileSystems = lib.mapAttrs (_: fileSystem: {
          inherit (fileSystem) device fsType options;
        }) (lib.filterAttrs (mountPoint: fileSystem: fileSystem.device == mountPoint) config.fileSystems);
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
