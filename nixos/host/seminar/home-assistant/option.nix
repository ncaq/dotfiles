# Home Assistantのモジュール同士が共有する値を宣言するオプション。
{ lib, config, ... }:
{
  options.local.homeAssistant = {
    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      # `services.home-assistant.config.http.server_port`には書けない。
      # Home AssistantはHTTPの設定をYAMLから読まなくなっていて、
      # 画面で変えた値を自分の状態として持つ。
      default = 8123;
      description = ''
        Home AssistantがHTTPで待ち受けるポート。
        上流の既定値と同じで、ここを変えてもHome Assistantの待ち受けは変わらない。
      '';
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # 画面のネットワークの設定の、インターネットとローカルネットワークの両方のURLに、
      # `https://`を付けて入力する。
      # YAMLに書けない理由は`container.nix`の`homeassistant.time_zone`と同じ。
      #
      # 開いているURLがどちらとも一致しないと、OAuthの入口を相対URLで答えるので、
      # Claude.aiのようなMCPのクライアントがログインする先を見付けられない。
      # ローカルネットワークを自動のままにすると、
      # 自宅LANには開けていないコンテナのアドレスを、テレビなどに再生させるURLに使う。
      default = "home-assistant.ncaq.net";
      description = "Cloudflare TunnelでHome Assistantを公開するホスト名。";
    };

    trustedProxy = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # 画面のネットワークの設定で、`X-Forwarded-For`を信頼するようにして、
      # 信頼できるプロキシにこのアドレスを入力する。
      # YAMLに書けない理由は`port`と同じ。
      # 設定した後の状態のファイルを先に置いておくこともできるが、
      # 形式は公開されていない内部のもので、合わなくなるとHTTPの待ち受けごと失敗する。
      #
      # cloudflaredはこのヘッダを付けて中継するので、設定しないと全ての要求が400で拒否される。
      # 間にCaddyを挟んでヘッダを取り除けば設定無しでも受け付けるが、
      # インターネットからの接続が全てローカルからに見えて、
      # ローカルに限ったwebhookやユーザの制限が効かなくなる。
      #
      # 設定が消えて画面が開けなくなった時は、ヘッダの付かない接続なら受け付けるので、
      # ホストからコンテナへ`ssh -L`で直に繋いで設定し直す。
      #
      # ログインの失敗が続いたIPアドレスを拒否する設定は、試行回数を無制限のままにして使わない。
      # トークンの無い要求や期限の切れた要求も失敗に数えられるので、
      # そこからOAuthの認証を始めるMCPのクライアントが拒否されて繋がらなくなる。
      default = config.machineAddresses.hass.host6;
      defaultText = lib.literalExpression "config.machineAddresses.hass.host6";
      description = "ホストのcloudflaredからの接続の、コンテナから見える送信元のアドレス。";
    };

    lanAddress4 = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # ルータのDHCPが配るのは100番までなので、その外から選んでいる。
      default = "192.168.10.188";
      description = ''
        コンテナが自宅LANで使うIPv4アドレス。
        DHCPに要る`AF_PACKET`を`nixos/container/hardening.nix`が禁止しているので、固定で割り当てる。
      '';
    };

    lanInterface = lib.mkOption {
      type = lib.types.str;
      default = config.local.lan.interface;
      defaultText = lib.literalExpression "config.local.lan.interface";
      description = ''
        コンテナへ自宅LANのmacvlanを渡す元になる、ホスト側のインタフェース名。
        実機の物理NICが無いテストVMでは差し替える。
      '';
    };
  };
}
