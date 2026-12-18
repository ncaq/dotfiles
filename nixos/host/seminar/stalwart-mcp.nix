# ThundermailのメールをAIエージェントから読むためのMCPサーバを動かすNixOS Containerの定義。
#
# stalwart-mcpはStalwartへJMAPで接続するMCPサーバで、
# 管理APIを使わずアカウント本人の資格情報だけで動くため、
# ホスト型のThundermailでも使える。
# Streamable HTTPで待ち受けて、
# Tailscale Serviceとしてtailnetへ、
# Cloudflare Tunnelの`stalwart-mcp.ncaq.net`としてインターネットへ公開する。
# インターネットの入口はClaude.aiのカスタムコネクタのためのもので、
# Claude Codeからもそのコネクタとして使う。
# コネクタはAnthropicのサーバから接続してくるので、
# CloudflareのWAFでAnthropicの出口のアドレスとJWTらしい`Authorization`以外を拒否している。
# WAFの設定はinfra.ncaq.netの`cloudflare/seminar_stalwart_mcp.tf`にある。
# 防御の本体はstalwart-mcpのJWTの検証で、WAFは補助。
#
# アプリパスワードはこのホストにだけ置いて、
# 接続してくるクライアントにはJWTだけを渡す。
# JWTのスコープで使えるツールを絞る。
# `sieve_put`はSieveで任意の宛先へ転送できるので`mail:send`が要る。
# 送信のツールは`capabilities.send`で別に止めている。
#
# JWTの発行(初回とトークンの更新時):
# ```
# sudo nixos-container run stalwart-mcp -- stalwart-mcp-token create --account thundermail --scopes mail:read,mail:modify,mail:send --expires 365
# ```
# 全てのトークンが同じ`auth_secret`で署名されるので、トークン単位では失効できない。
# 漏れたら`auth_secret`を変えて全て作り直す。
# Claude.aiのコネクタは認証の設定を後から変えられないので、
# トークンを変える時はコネクタを削除して追加し直す。
# 追加する時はURLに`https://stalwart-mcp.ncaq.net/mcp`を入れ、
# サインイン方法に「API キー」を選んでJWTを設定する。
# `Authorization`の`Bearer`はClaudeが自動で付ける。
# URLを入れた直後の確認はヘッダ無しで送られるのでWAFに403で拒否されるが、
# 「そのまま続ける」で無視すれば追加できる。
{
  pkgs,
  lib,
  config,
  hardening,
  ...
}:
let
  addr = config.machineAddresses.stalwart-mcp;
  port = 3000;
  serviceName = "stalwart-mcp";
  tailnetHost = "${serviceName}.${config.local.tailscale.tailnet}";
  publicHost = "${serviceName}.ncaq.net";
  accountName = "thundermail";
  credentialName = "stalwart-mcp-env";
  systemCredential = "/run/credentials/@system/${credentialName}";

  # 秘密を含まない設定だけをstoreに置く。
  # アプリパスワードとJWTの秘密は環境変数で渡す。
  #
  # `password_command`を使わないのは、
  # それを含む設定ファイルを上流が起動時に検査して、
  # 所有者が実行ユーザでないと読み込みを拒否するため。
  # storeのファイルはその条件を満たせない。
  # `password_env`ならこの検査は走らない。
  configFile = (pkgs.formats.toml { }).generate "stalwart-mcp.toml" {
    default_account = accountName;
    accounts = [
      {
        name = accountName;
        # `/.well-known/jmap`からJMAPのセッションの場所を引く。
        url = "https://mail.thundermail.com";
        # エイリアスのアドレスをそのままログイン名に使う。
        # `home/core/accounts.nix`のメールのアカウントと同じ。
        username = "ncaq@ncaq.net";
        password_env = "STALWART_PASSWORD";
      }
    ];
    capabilities = {
      send = false; # 送信は署名周りの環境整備が整ってから。
      spam_training = true; # スパム関係のルール整理はエージェントにもやらせたい。
      masked_email = false; # マスクドアドレスの作成は今のところ不要。
      vacation = false; # 不在応答含む送信は署名周りの環境整備が整ってから。
      delete = false; # ゴミ箱までの移動しか許可しない。
      sieve = true; # フィルタの操作はエージェントにやらせたい。
    };
    server = {
      # 空のままだとloopbackのHostしか通さない。
      # Tailscale ServeもcloudflaredもクライアントのHostをそのまま渡す。
      # これを設定すると`auth.secret`が無い時に起動を拒否するので、
      # 中継の後ろでloopbackとして扱われて認証を素通りすることも無い。
      allowed_hosts = [
        tailnetHost
        publicHost
      ];
    };
  };

  # 設定と秘密の環境変数を揃えてコマンドを実行する。
  # `token create`はJWTの秘密を読むので、手で叩く時にも環境変数が要る。
  withEnv = pkgs.writeShellApplication {
    name = "stalwart-mcp-token";
    text = ''
      set -a
      # shellcheck source=/dev/null
      source ${systemCredential}
      set +a
      exec ${lib.getExe pkgs.stalwart-mcp} --config ${configFile} token "$@"
    '';
  };
in
{
  # 出口はインターネットだけ。
  # 接続先のmail.thundermail.comはホスト名でしか絞れないので、
  # 自宅LANとtailnetと他のコンテナへ出さないところまでにする。
  # 資格情報はThundermailのものしか持っていないので、
  # 他のインターネットの宛先へ繋げても得るものは無い。
  local.machineEgress.stalwart-mcp.internet = true;

  containers.stalwart-mcp = {
    # ホストのrootとしてsopsのテンプレートを読み、コンテナのPID 1のcredentialへ渡す。
    # privateUsersでUIDが変換されるため、
    # ホスト側のroot専用のファイルをそのままbindしてもコンテナからは読めない。
    extraFlags = [
      "--load-credential=${credentialName}:${config.sops.templates.${credentialName}.path}"
    ];
    config = {
      environment.systemPackages = [ withEnv ];
      systemd.services.stalwart-mcp = {
        description = "MCP server for Stalwart Mail Server";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig = hardening.network // {
          # 状態を持たないので固定のユーザは要らない。
          DynamicUser = true;
          # 待ち受けは設定ファイルの`server.bind`ではなく`--bind`で決まり、
          # 渡さないとstdioで待ち受ける。
          #
          # 全てのアドレスで待ち受けて、接続元はfirewallで絞る。
          # コンテナのアドレスを直接書くと、
          # 起動直後のIPv6のアドレスが重複検出を終えるまではbindに失敗する。
          ExecStart = "${lib.getExe pkgs.stalwart-mcp} --config ${configFile} serve --bind [::]:${toString port}";
          # コンテナのPID 1が受け取ったシステムのcredentialを直接読む。
          # `/run/credentials/@system`はコンテナの中でもroot専用で、
          # DynamicUserのプロセスからは読めない。
          # `LoadCredential`と`%d`の組み合わせを使わないのは、
          # systemdがサービス個別のcredentialを用意するより前にEnvironmentFileを読み込むため。
          EnvironmentFile = systemCredential;
          Restart = "on-failure";
          # 全てのアカウントの接続に失敗すると起動が終了する。
          # Thundermailが一時的に落ちている間に再起動を使い切らないように間を空ける。
          RestartSec = "30s";
        };
      };
      # Tailscale Serveの転送はホストのtailscaledから、
      # Cloudflare Tunnelの転送はホストのcloudflaredから来る。
      # どちらも送信元はvethのホスト側のアドレスになるので、そこからの接続だけを許可する。
      #
      # `extraInputRules`はnftables backendでしか適用されず、
      # iptables backendでは何の警告もなく無視される。
      # 全てのコンテナのbackendは`nixos/container/template.nix`がnftablesにしている。
      networking.firewall.extraInputRules = ''
        ip6 saddr ${addr.host6} tcp dport ${toString port} accept
      '';
    };
  };

  # Caddyで中継せずにコンテナへ直接転送する。
  # 理由は`nixos/core/tailscale-serve.nix`の「転送先」に書いている。
  local.tailscaleServe.services.stalwart-mcp = {
    service = "svc:${serviceName}";
    label = "stalwart-mcp";
    address = addr.guest6;
    inherit port;
  };

  systemd.services."container@stalwart-mcp" = {
    requires = [ "sops-install-secrets.service" ];
    after = [ "sops-install-secrets.service" ];
  };

  sops = {
    templates.${credentialName} = {
      content = ''
        STALWART_PASSWORD=${config.sops.placeholder."stalwart-mcp-app-password"}
        STALWART_MCP_AUTH_SECRET=${config.sops.placeholder."stalwart-mcp-auth-secret"}
      '';
      restartUnits = [ "container@stalwart-mcp.service" ];
    };
    # 作成方法(初回のみ):
    # Thundermailの設定画面でアプリパスワードを発行する。
    # JWTの秘密は上流の`token create`が生成するものと同じく、
    # 英小文字と数字の64文字にする。
    # ```
    # tr -dc 'a-z0-9' < /dev/urandom | head -c 64
    # ```
    # その後`sops secrets/seminar/stalwart-mcp.yaml`で以下を設定する:
    # ```
    # app_password: <アプリパスワード>
    # auth_secret: <JWTの秘密>
    # ```
    # JWTの秘密を変えると発行済みのトークンは全て無効になる。
    secrets = {
      "stalwart-mcp-app-password" = {
        sopsFile = ../../../secrets/seminar/stalwart-mcp.yaml;
        key = "app_password";
      };
      "stalwart-mcp-auth-secret" = {
        sopsFile = ../../../secrets/seminar/stalwart-mcp.yaml;
        key = "auth_secret";
      };
    };
  };
}
