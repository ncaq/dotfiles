# フェイルオーバ付きのOllamaへ繋ぐ全てのコンテナから、
# 名前を引いてホストのCaddyへ届くことを、実機の構成で確かめる。
#
# 名前とCaddyの待ち受けとfirewallの許可は、`ollama-failover.nix`がコンテナの一覧から組み立てる。
# どれかが欠けても評価とブートは通り、そのコンテナからOllamaだけが使えなくなる。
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

  rules = parse config.networking.nftables.tables.nixos-fw.content;
  isReachable =
    client:
    let
      address = config.machineAddresses.${client}.host6;
    in
    lib.elem hostName (config.containers.${client}.config.networking.hosts.${address} or [ ])
    && lib.elem "[${address}]" config.services.caddy.virtualHosts.":${port}".listenAddresses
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
  unreachable == [ ]
) "名前とCaddyの待ち受けとfirewallの許可が揃っていないコンテナがあります: ${lib.concatStringsSep ", " unreachable}";
true
