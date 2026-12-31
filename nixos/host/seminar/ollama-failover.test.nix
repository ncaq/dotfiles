# `svc:ollama`を使う全てのコンテナから、
# 名前を引いてServiceへ届くことと、Serviceの先でCaddyが待ち受けていることを、実機の構成で確かめる。
#
# 名前と転送の許可は、`ollama-failover.nix`がコンテナの一覧から組み立てる。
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

  hostName = lib.removePrefix "https://" url;
  serve = config.local.tailscaleServe.services.ollama-failover;

  rules = parse config.networking.nftables.tables.machine-egress.content;
  addressesOf =
    client:
    lib.attrNames (
      lib.filterAttrs (_: lib.elem hostName) config.containers.${client}.config.networking.hosts
    );
  isReachable =
    client:
    let
      addresses = addressesOf client;
    in
    addresses != [ ]
    && lib.all (
      address:
      lib.any (matches [
        config.local.machineEgress.${client}.interface
        "daddr"
        address
        "443"
        "accept"
      ]) rules
    ) addresses;
  unreachable = lib.filter (client: !isReachable client) clients;
in
assert lib.assertMsg (clients != [ ]) "svc:ollamaへ繋ぐコンテナがありません";
assert lib.assertMsg (
  hostName == "${lib.removePrefix "svc:" serve.service}.${config.local.tailscale.tailnet}"
) "URLの名前と広告しているServiceの名前が違います: ${hostName}, ${serve.service}";
assert lib.assertMsg (lib.elem "[${serve.address}]"
  config.services.caddy.virtualHosts.":${toString serve.port}".listenAddresses
) "Serviceの転送先でCaddyが待ち受けていません";
assert lib.assertMsg (
  unreachable == [ ]
) "名前と転送の許可が揃っていないコンテナがあります: ${lib.concatStringsSep ", " unreachable}";
true
