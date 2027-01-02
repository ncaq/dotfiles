# `tailscale-serve.nix`が立てるHTTPSリダイレクタの振る舞いを確認します。
# Hostを透過させてリダイレクト先を組み立てる、
# 308でメソッドを保存する、
# tailnet外のHostを弾く、
# というどれもが設定の書き換えで静かに壊れます。
# 実機のServiceの転送先が待ち受けていることは、ホストをブートするテストで見ています。
#
# tailscaledは動かさないので、
# Tailscale Serve経由ではなくリダイレクタのポートへ直接投げます。
# Serviceを登録するユニットは起動に失敗しますが、リダイレクタには関わりません。
{
  lib,
  testers,
  localLib,
}:
let
  inherit (localLib) tailnet;
  # `address`を渡すServiceの転送先。
  # コンテナのアドレスに見立てたULAにします。
  directAddress = "fdf2:a855:5a3f:100::1";
in
testers.runNixOSTest {
  name = "tailscale-serve";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs = {
    inherit (localLib) hardening;
    inherit localLib;
  };

  containers.machine =
    { lib, ... }:
    {
      imports = [ ./tailscale-serve.nix ];
      # `nixos/core/tailscale.nix`が定義するオプションのうち、リダイレクタが読むものだけを用意します。
      # モジュールごと読み込むとtailscaledが有効になり、認証できずに起動を粘ります。
      options.local.tailscale.tailnet = lib.mkOption {
        type = lib.types.str;
        default = tailnet;
      };
      config.local.tailscaleServe.services = {
        example = {
          service = "svc:example";
          label = "Example";
          port = 8000;
        };
        direct = {
          service = "svc:direct";
          label = "Direct";
          address = directAddress;
          port = 9000;
        };
        raw = {
          service = "svc:raw";
          label = "Raw";
          protocol = "tcp";
          address = directAddress;
          port = 10000;
        };
        # 属性名とService名が違うもの。
        attribute = {
          service = "svc:published";
          label = "Published";
          port = 11000;
        };
      };
    };

  # Serviceを登録するコマンドの転送先は、構成を評価した`ExecStart`で見ます。
  # 実際に転送できるかはtailscaledが要るので見ません。
  testScript =
    { containers, ... }:
    let
      inherit (containers.machine.systemd) services;
      commandsOf = name: services."tailscale-serve-${name}".serviceConfig.ExecStart;
      redirect = "--http=80 http://[::1]:${toString containers.machine.local.tailscaleServe.redirectPort}";
      # 登録するリスナの全て。
      # HTTPではないServiceに、HTTPSやリダイレクタのリスナが付かないことも見ます。
      expectations = {
        example = [
          "--https=443 http://[::1]:8000"
          redirect
        ];
        direct = [
          "--https=443 http://[${directAddress}]:9000"
          redirect
        ];
        raw = [ "--tcp=10000 tcp://[${directAddress}]:10000" ];
      };
      matchesAll =
        expected: commands:
        lib.length expected == lib.length commands
        && lib.all lib.id (lib.zipListsWith lib.hasSuffix expected commands);
      mismatches = lib.filterAttrs (name: expected: !matchesAll expected (commandsOf name)) expectations;
    in
    # 属性名から決めると、Service名だけを変えた時に同じユニットのままになって、
    # 古いServiceが公開されたまま残ります。
    assert lib.assertMsg (
      services ? tailscale-serve-published && !(services ? tailscale-serve-attribute)
    ) "ユニット名がService名から決まっていません";
    assert lib.assertMsg (mismatches == { })
      "Serviceの転送先が違います: ${
        lib.concatMapAttrsStringSep ", " (name: _: "${name}: ${toString (commandsOf name)}") mismatches
      }";
    localLib.nixosTestScript.fromFile ./tailscale-serve.test.py {
      symbols = [ "machine" ];
      args = {
        redirect_port = containers.machine.local.tailscaleServe.redirectPort;
        inherit tailnet;
      };
    };
}
