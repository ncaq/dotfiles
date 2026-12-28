/**
  Home Assistantの、画面のシステムのネットワークの設定にある項目を宣言する。

  HTTPの設定と使うインタフェースは、YAMLからは読まれない。
  URLはYAMLにも書けるが、`container.nix`の`homeassistant.time_zone`に書いた通り、
  1つでも書くと自宅の位置なども画面から変えられなくなる。
  そこで、Home Assistantが自分の状態を持つ`.storage`のファイルへ、起動する前に書き込む。
  画面で変えても、次に起動した時にここの値へ戻る。
*/
{ config, localLib, ... }:
let
  inherit (config.local.homeAssistant)
    port
    hostName
    lanInterface
    updateStorage
    ;
  addr = config.machineAddresses.hass;
  url = "https://${hostName}";
in
{
  containers.hass.config =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      # `.storage`の形式は公開されていない内部のもので、上流の更新で変わる。
      # 最初の版の形で書けば、今の版の形への変換はHome Assistantがする。
      # 最初の版の形はもう変わらないので、更新に合わせて書き直さずに済む。
      # 変換されなくなったことには、ブートテストの`home-assistant-proxy`と`home-assistant-lan-ipv4`で気付ける。
      storageFile =
        key: data:
        pkgs.writeText "home-assistant-storage-${key}.json" (
          builtins.toJSON {
            version = 1;
            minor_version = 1;
            inherit key data;
          }
        );

      http = storageFile "http" {
        server_port = port;
        # cloudflaredが付ける`X-Forwarded-For`から、本当の接続元を読ませる。
        # 信頼するプロキシを設定しないと、このヘッダの付いた要求は全て400で拒否される。
        # 間にCaddyを挟んでヘッダを取り除けば設定無しでも受け付けるが、
        # インターネットからの接続が全てローカルからに見えて、
        # ローカルに限ったwebhookやユーザの制限が効かなくなる。
        use_x_forwarded_for = true;
        trusted_proxies = [ addr.host6 ];
        # ログインの失敗が続いたIPアドレスを拒否する`login_attempts_threshold`は使わない。
        # トークンの無い要求も失敗に数えられるので、
        # Claude.aiの全ての利用者で共有しているアドレスが、他人のせいで拒否されうる。
        # 総当たりは、infra.ncaq.netの`cloudflare/seminar_home_assistant.tf`のレート制限で抑える。
      };

      # mDNSとSSDPとDHCPの監視に使うインタフェース。
      # 既定ではIPv4のデフォルト経路のあるものだけになる。
      # Matter以外の機器を検出したり`.local`の名前で繋いだりするために、
      # 経路に依らずに自宅LANのmacvlanを使わせる。
      network = storageFile "core.network" {
        configured_adapters = [
          "eth0"
          (localLib.nspawnIfname "mv-${lanInterface}")
        ];
      };

      # 開いているURLがどちらとも一致しないと、OAuthの入口を相対URLで答えるので、
      # Claude.aiのようなMCPのクライアントがログインする先を見付けられない。
      # `internal_url`を空にすると、
      # 自宅LANには開けていないコンテナのアドレスを、テレビなどに再生させるURLに使う。
      setUrls = pkgs.writeText "home-assistant-set-urls.jq" ''
        .data += ${
          builtins.toJSON {
            internal_url = url;
            external_url = url;
          }
        }
      '';

      writeStorage = pkgs.writeShellApplication {
        name = "home-assistant-write-network-storage";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          cd ${lib.escapeShellArg config.services.home-assistant.configDir}
          mkdir -p .storage
          install --mode=0600 ${http} .storage/http
          install --mode=0600 ${network} .storage/core.network
          # 画面で設定した自宅の位置なども入っているので、宣言した項目だけを書き換える。
          ${lib.getExe updateStorage} core.config --from-file ${setUrls}
        '';
      };
    in
    {
      systemd.services.home-assistant.preStart = lib.getExe writeStorage;
    };
}
