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
{ testers, localLib }:
let
  inherit (localLib) tailnet;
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
        local.tailscaleServe.services.example = {
          service = "svc:example";
          label = "Example";
          port = 8000;
        };
        environment.systemPackages = [ pkgs.curl ];
      };
    };

  testScript =
    { containers, ... }:
    localLib.nixosTestScript.fromFile ./tailscale-serve.test.py {
      symbols = [ "machine" ];
      args = {
        redirect_port = containers.machine.local.tailscaleServe.redirectPort;
        inherit tailnet;
      };
    };
}
