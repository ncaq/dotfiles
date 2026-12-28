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
  inherit (config.local.homeAssistant) port hostName lanInterface;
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
        # ログインの失敗がこの回数になったIPアドレスを拒否する。
        #
        # トークンの無い要求や期限の切れた要求も失敗に数えられて、時間が経っても減らない。
        # 数え直しになるのは、同じアドレスから画面かアプリでログインした状態で繋いだ時と、
        # Home Assistantを再起動した時だけなので、
        # MCPだけを使うClaude.aiのサーバのアドレスでは、再起動するまで溜まり続ける。
        # トークンの期限は30分なので、1000回に届くのは休み無く使っても20日ほど先になる。
        # 100回のように小さくすると、普段の使い方でも届きうる。
        #
        # 拒否は自動では解けない。
        # 解くには、`ip_bans.yaml`から該当するアドレスを消して再起動する。
        login_attempts_threshold = 1000;
      };

      # mDNSとSSDPに使うインタフェース。
      # 既定ではデフォルト経路のある、ホストとのvethだけになる。
      # Matter以外の機器を検出したり`.local`の名前で繋いだりするために、自宅LANのmacvlanも使わせる。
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
      core = storageFile "core.config" {
        internal_url = url;
        external_url = url;
      };

      writeStorage = pkgs.writeShellApplication {
        name = "home-assistant-write-storage";
        runtimeInputs = with pkgs; [
          coreutils
          jq
        ];
        text = ''
          cd ${lib.escapeShellArg config.services.home-assistant.configDir}
          mkdir -p .storage
          cd .storage
          install --mode=0600 ${http} http
          install --mode=0600 ${network} core.network
          # 画面で設定した自宅の位置なども入っているので、宣言した項目だけを書き換える。
          # 書き込みの途中で止まっても失わないように、別のファイルに書いてから置き換える。
          if [[ -e core.config ]]; then
            jq --slurpfile declared ${core} '.data += $declared[0].data' core.config >core.config.new
            mv core.config.new core.config
          else
            install --mode=0600 ${core} core.config
          fi
        '';
      };
    in
    {
      systemd.services.home-assistant.preStart = lib.getExe writeStorage;
    };
}
