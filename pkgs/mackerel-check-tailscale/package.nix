# このホストがtailnetに繋がっているかを確かめる、Mackerelのチェックのコマンド。
#
# `nixos/host/seminar/mackerel.nix`がチェックとして登録する。
# 引数は取らない。
#
# tailscaledが動いているだけでなく、
# コントロールプレーンからこのノードがオンラインに見えていることまで確かめます。
# この2つを両方見る既存のチェックのプラグインは見つかりませんでした。
#
# Tailscaleが公式に提供しているローカルAPIのクライアントがGoなので、
# `tailscale status --json`の出力を読むのではなく、
# 公式のクライアントでtailscaledへ直に問い合わせます。
{
  lib,
  buildGoModule,
}:
buildGoModule {
  pname = "mackerel-check-tailscale";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./go.sum
      ./main.go
      ./main_test.go
    ];
  };

  # Goの依存はRenovateの対象から外していて、手で更新します(`renovate.json`)。
  # `tailscale.com`の版は、nixpkgsの`tailscale`の版に揃えます。
  vendorHash = "sha256-DT77QCjv/gdTKtjkP6CpgY/utAlSnB9uBJs3SubmsvM=";

  meta = {
    description = "Mackerel check plugin that reports whether this node is connected to the tailnet";
    mainProgram = "mackerel-check-tailscale";
    license = lib.licenses.asl20;
  };
}
