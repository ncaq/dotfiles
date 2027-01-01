# フェイルオーバ付きのOllamaへ、
# 使う全てのコンテナからは名前を引いて、tailnetの端末からは`svc:ollama`を通して、
# ホストのCaddyへ届くことを、実機の構成で確かめる。
#
# 名前とCaddyの待ち受けとfirewallの許可は、`ollama-failover.nix`がコンテナの一覧から組み立てる。
# どれかが欠けても評価とブートは通り、その入口からOllamaだけが使えなくなる。
{
  lib,
  localLib,
  seminar,
}:
let
  inherit (seminar) config;
  inherit (config.local.ollamaFailover) clients url;
  inherit (localLib.nftablesRules) parse matches;

  # `http://<名前>:<ポート>`の形。
  endpoint = lib.splitString ":" (lib.removePrefix "http://" url);
  hostName = lib.head endpoint;
  port = lib.last endpoint;

  serve = config.local.tailscaleServe.services.ollama-failover;
  listens =
    address: lib.elem "[${address}]" config.services.caddy.virtualHosts.":${port}".listenAddresses;

  rules = parse config.networking.nftables.tables.nixos-fw.content;
  isReachable =
    client:
    let
      address = config.machineAddresses.${client}.host6;
    in
    lib.elem hostName (config.containers.${client}.config.networking.hosts.${address} or [ ])
    && listens address
    && lib.any (matches [
      config.local.machineEgress.${client}.interface
      "daddr"
      address
      port
      "accept"
    ]) rules;
  unreachable = lib.filter (client: !isReachable client) clients;
in
assert lib.assertMsg (clients != [ ]) "フェイルオーバ付きのOllamaへ繋ぐコンテナがありません";
assert lib.assertMsg (
  toString serve.port == port && listens serve.address
) "${serve.service}の転送先でCaddyが待ち受けていません";
assert lib.assertMsg (
  unreachable == [ ]
) "名前とCaddyの待ち受けとfirewallの許可が揃っていないコンテナがあります: ${lib.concatStringsSep ", " unreachable}";
true
