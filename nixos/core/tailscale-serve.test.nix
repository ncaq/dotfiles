# `tailscale-serve.nix`が立てるHTTPSリダイレクタの振る舞いを確認します。
# Hostを透過させてリダイレクト先を組み立てる、
# 308でメソッドを保存する、
# tailnet外のHostを弾く、
# というどれもが設定の書き換えで静かに壊れます。
#
# systemd-nspawnのコンテナの中で、`tailscale-serve.nix`だけを読み込んでServiceを1つ宣言したマシンを動かします。
# リダイレクタはServiceを公開するホストの全てで同じなので、ホストをブートするテストではなくここに置いています。
# 実機のServiceの転送先が待ち受けていることは、ホストをブートするテストで見ています。
# 実行するnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いてあります。
#
# tailscaledは動かさないので、
# Tailscale Serve経由ではなくリダイレクタのポートへ直接投げます。
# Serviceを登録するユニットは起動に失敗しますが、リダイレクタには関わりません。
#
# Serviceを登録するコマンドの転送先は、構成を評価した`ExecStart`で見ます。
# 既定ではホストのloopbackへ、`address`を渡せばそのアドレスへ転送します。
# 実際に転送できるかはtailscaledが要るので見ません。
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

  node.specialArgs = {
    inherit (localLib) hardening;
    inherit localLib;
  };

  containers.machine =
    { pkgs, lib, ... }:
    {
      imports = [ ./tailscale-serve.nix ];
      # `nixos/core/tailscale.nix`が定義するオプションのうち、リダイレクタが読むものだけを用意します。
      # モジュールごと読み込むとtailscaledが有効になり、認証できずに起動を粘ります。
      options.local.tailscale.tailnet = lib.mkOption {
        type = lib.types.str;
        default = tailnet;
      };
      config = {
        local.tailscaleServe.services = {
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
        };
        environment.systemPackages = [ pkgs.curl ];
      };
    };

  testScript =
    { containers, ... }:
    let
      # HTTPSのリスナを登録するコマンド。
      # HTTPのリスナはどのServiceでもリダイレクタへ転送するので見ません。
      httpsCommandOf =
        name:
        lib.findFirst (lib.hasInfix "--https=443") ""
          containers.machine.systemd.services."tailscale-serve-${name}".serviceConfig.ExecStart;
      expectations = {
        example = "--https=443 http://[::1]:8000";
        direct = "--https=443 http://[${directAddress}]:9000";
      };
      mismatches = lib.filterAttrs (
        name: expected: !lib.hasSuffix expected (httpsCommandOf name)
      ) expectations;
    in
    assert lib.assertMsg (mismatches == { })
      "Serviceの転送先が違います: ${
        lib.concatMapAttrsStringSep ", " (name: _: "${name}: ${httpsCommandOf name}") mismatches
      }";
    localLib.nixosTestScript.fromFile ./tailscale-serve.test.py {
      symbols = [ "machine" ];
      args = {
        redirect_port = containers.machine.local.tailscaleServe.redirectPort;
        inherit tailnet;
      };
    };
}
