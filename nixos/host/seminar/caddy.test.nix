# ホストのCaddyのniks3の入口が、静的なAPIトークンを拒否することを、実機の設定で確認します。
#
# この入口はCloudflare Tunnelを通らないので、CloudflareのWAFが掛かりません。
# ランナのジョブは持ち込まれたコードが動くので、
# Caddyが同じ条件で拒否しないと、漏れた静的なAPIトークンで任意のNARを署名付きで置けてしまいます。
# 条件が崩れて素通りになっても、評価とブートは通ったままになります。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config;
  instances = lib.attrNames config.local.niks3.instances;
  virtualHosts = lib.getAttrs (map (
    name: "${name}.ncaq.net"
  ) instances) config.services.caddy.virtualHosts;

  bracket = address: "[${address}]";
  unbracket = address: lib.removePrefix "[" (lib.removeSuffix "]" address);
  # niks3の名前から、Caddyがその名前を受けるアドレスへの対応です。
  addresses = lib.mapAttrs (_: host: map unbracket host.listenAddresses) virtualHosts;
  backendAddresses = map (name: config.machineAddresses.${name}.guest6) instances;
in
assert lib.assertMsg (
  addresses != { } && lib.all (listens: listens != [ ]) (lib.attrValues addresses)
) "ホストのCaddyがniks3の名前を受けるアドレスがありません: ${builtins.toJSON addresses}";
testers.runNixOSTest {
  name = "seminar-caddy";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  containers.machine = {
    # 実機ではvethのホスト側に付くアドレスと、転送先のniks3のアドレスです。
    networking.interfaces.lo.ipv6.addresses = map (address: {
      inherit address;
      prefixLength = 128;
    }) (lib.unique (lib.concatLists (lib.attrValues addresses)) ++ backendAddresses);
    services.caddy = {
      enable = true;
      virtualHosts =
        lib.mapAttrs (_: host: {
          inherit (host) listenAddresses;
          # 実機の証明書はACMEで取るので、Caddyに自己署名の証明書を作らせます。
          extraConfig = ''
            tls internal
            ${host.extraConfig}
          '';
        }) virtualHosts
        // {
          # 転送先のniks3の代わりです。
          ":${toString config.local.niks3.port}" = {
            listenAddresses = map bracket backendAddresses;
            extraConfig = ''respond "niks3"'';
          };
        };
    };
  };

  testScript = localLib.nixosTestScript.fromFile ./caddy.test.py {
    symbols = [ "machine" ];
    args = { inherit addresses; };
  };
}
