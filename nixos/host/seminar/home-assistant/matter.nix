/**
  Matterのコントローラを、Home Assistantと同じコンテナで動かす。

  Matterは、リンクローカルのIPv6とマルチキャストで同じLANの機器と話す。
  ホストを経由する転送やmDNSの中継では届かないので、
  コンテナに自宅LANへ直に繋がるmacvlanのインタフェースを持たせる。
  ホストのネットワーク名前空間を共有しなくて済み、
  matterjs-serverの`docs/os_requirements.md`が求める、
  IPv6の転送を切ることやconntrackの設定も、コンテナの中だけで済む。

  macvlanの通信はホストのfirewallも`local.machineEgress`も通らない。
  自宅LANから入ってくるものはコンテナの中のfirewallで絞る。

  Home AssistantのMatterの統合を画面から追加する時は、
  接続先は既定の`ws://localhost:5580/ws`のままでよい。

  Home Assistant自身がmDNSに使うのは、既定ではデフォルト経路のある、ホストとのvethだけになる。
  Matter以外の機器を検出したり`.local`の名前で繋いだりするには、
  画面のシステムのネットワークの設定で、このインタフェースも選ぶ。
  YAMLには書けない。
*/
{
  config,
  localLib,
  utils,
  ...
}:
let
  inherit (config.local.homeAssistant) lanInterface;
  # nspawnがコンテナの中のmacvlanに付ける名前。
  guestLanInterface = localLib.nspawnIfname "mv-${lanInterface}";
  lanDevice = "sys-subsystem-net-devices-${utils.escapeSystemdPath lanInterface}.device";
  stateDir = "/var/lib/matterjs-server";
in
{
  # nspawnは、macvlanの元のインタフェースがまだ無いとコンテナを起動できない。
  # nixpkgsのモジュールは`interfaces`に書いたものしか待たない。
  systemd.services."container@hass" = {
    wants = [ lanDevice ];
    after = [ lanDevice ];
  };

  containers.hass = {
    macvlans = [ lanInterface ];
    local.persist = [ stateDir ];
    config =
      { lib, config, ... }:
      {
        services = {
          home-assistant.extraComponents = [ "matter" ];
          matterjs-server = {
            enable = true;
            # 認証の無いWebSocketなので、同じコンテナのHome Assistantにだけ見せる。
            listenAddress = "::1";
            # ホストとのvethへmDNSを出さない。
            extraArgs = [ "--primary-interface=${guestLanInterface}" ];
          };
        };

        systemd = {
          # Home Assistantは、起動した時に持っていたアドレスでだけmDNSを待ち受ける。
          # 先に起動すると、動いたまま、LANの機器の検出と`.local`の名前の解決だけができなくなる。
          # 待つのはリンクローカルのアドレスまでで、ルータが落ちていても付く。
          # LANに繋がらない時もHome Assistantは使えるように、待ち切れなければそのまま起動する。
          services.home-assistant = {
            after = [ "systemd-networkd.service" ];
            # Home Assistantのユニットの隔離の外で動かして、networkdの状態を読めるようにする。
            serviceConfig.ExecStartPre = lib.mkBefore [
              "-+${config.systemd.package}/lib/systemd/systemd-networkd-wait-online --interface=${guestLanInterface}:degraded --timeout=10"
            ];
          };

          services.matterjs-server.serviceConfig = {
            # nixpkgsのモジュールはDynamicUserで動かすので、
            # bind mountしたStateDirectoryを固定ユーザで扱えるように上書きする。
            DynamicUser = lib.mkForce false;
            User = "hass";
            Group = "hass";
            # `local.persist`がホスト側に用意する`0750`と揃える(`nixos/container/template.nix`)。
            StateDirectoryMode = lib.mkForce "0750";
            # LANの機器と直に話すので、乗っ取られた時に、
            # 同じユーザのHome Assistantの認証情報まで読まれないようにする。
            # `/proc`のHome Assistantのプロセスから辿る道は、
            # nixpkgsのモジュールの`PrivateUsers`と`ProtectProc`で塞がっている。
            InaccessiblePaths = [ config.services.home-assistant.configDir ];
            # LANのインタフェースにアドレスがまだ無いと、起動に失敗して終了する。
            # nixpkgsのモジュールは再起動を設定していない。
            Restart = "on-failure";
            RestartSec = "5s";
          };

          # ホストとのvethはコンテナの起動スクリプトが設定していて、ここでは触らない。
          network = {
            enable = true;
            # LANのインタフェースは、ルータの広告を受け取るまで設定が終わらない。
            # 待たせると、ルータが落ちている間は、
            # Home Assistantを含むコンテナの全体が起動の制限時間を超えて失敗し続ける。
            # インターネットへ出るvethは、systemdが動き出す前に設定が終わっている。
            wait-online.enable = false;
            networks."20-lan" = {
              matchConfig.Name = guestLanInterface;
              networkConfig = {
                # MatterはIPv6だけで話すので、IPv4のアドレスは取らない。
                DHCP = "no";
                IPv6AcceptRA = true;
                # 既定では有効で、`AF_PACKET`のソケットを使う。
                # `nixos/container/hardening.nix`が禁止しているので開けず、
                # インタフェースの設定の全体が失敗して、ルータの広告も受け取らなくなる。
                LLDP = false;
              };
              ipv6AcceptRAConfig = {
                # インターネットへは、他のコンテナと同じくホストとのvethから出る。
                # ルータの広告からは、自分のアドレスと、
                # Threadのボーダールータが配る経路だけを受け取る。
                UseGateway = false;
                UseDNS = false;
                UseDomains = false;
                DHCPv6Client = false;
                # `UseGateway`で止まるのはデフォルト経路だけで、
                # 広告に含まれる個別の経路は宛先を問わず受け取る。
                # 自宅LANの機器が流す偽の広告でインターネット宛の通信を奪われないように、
                # Threadのボーダールータが配るULAに絞る。
                #
                # 絞れるのは経路として配られたものだけで、
                # LANに直結していると名乗るプレフィックスは`2000::/3`のように広くても受け取る。
                # それで奪われる分は防いでいない。
                # 許可するプレフィックスを書けば防げるが、
                # 自宅のプレフィックスはISPが配る値で、変わると機器に届かなくなる。
                RouteAllowList = [ "fd00::/8" ];
                # ホストのアドレスもULAなので、上の絞り込みだけでは守れない。
                # 既定の512では、コンテナの起動スクリプトが張るホストへの経路の1024に勝ち、
                # Caddyへの平文のHTTPの応答がLANへ流れる。
                RouteMetric = 4096;
              };
            };
          };
        };

        # 機器を見付けるmDNSの応答だけを受ける。
        # 応答は問い合わせへの返事としてconntrackに載らないので、明示して開ける。
        # LANのインタフェースにはグローバルなアドレスも付くので、
        # ルータを越えないリンクローカルの送信元とマルチキャストの宛先に絞る。
        networking.firewall.extraInputRules = ''
          iifname "${guestLanInterface}" ip6 saddr fe80::/10 udp dport 5353 accept comment "mDNS from LAN"
          iifname "${guestLanInterface}" ip6 daddr ff02::fb udp dport 5353 accept comment "mDNS multicast from LAN"
        '';

        # 機器からの状態の通知は、
        # コントローラが張った購読のやり取りの続きとして、間を空けて届く。
        # 間隔はハブで60秒ほど、仕様では最大で1時間になる。
        # 短く終わったUDPのやり取りの追跡は既定では30秒で消えるので、
        # そのままでは後から届いた通知がコンテナのfirewallに落とされる。
        # 値はmatterjs-serverの`docs/os_requirements.md`の推奨に合わせる。
        boot.kernel.sysctl = {
          "net.netfilter.nf_conntrack_udp_timeout" = 3700;
          "net.netfilter.nf_conntrack_udp_timeout_stream" = 3700;
        };
      };
  };
}
