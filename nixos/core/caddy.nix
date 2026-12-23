# Caddyを動かすホスト全てに共通の設定。
# コンテナの中のCaddyは別の構成なので、ここの設定は及ばない。
{
  lib,
  config,
  hardening,
  ...
}:
{
  config = lib.mkIf config.services.caddy.enable {
    systemd.services.caddy = {
      # パッケージのユニットとnixpkgsのモジュールは一部しか制限をかけないので、
      # 共通のハードニングを足す。
      # 書き込む先はnixpkgsのモジュールが`ReadWritePaths`などで用意している。
      serviceConfig = hardening.network // {
        # パッケージのユニットが`AmbientCapabilities`で渡す2つは残す。
        # `CAP_NET_BIND_SERVICE`は443などで待ち受けるため、
        # `CAP_NET_ADMIN`はHTTP/3のUDPバッファを広げるため。
        CapabilityBoundingSet = [
          "CAP_NET_ADMIN"
          "CAP_NET_BIND_SERVICE"
        ];
        # admin APIのソケットを置く。
        # `/run`直下はcaddyユーザに書けないのでsystemdにディレクトリを用意させる。
        RuntimeDirectory = "caddy";
      };
      # 設定の変更だけならreloadで済みますが、
      # パッケージが変わるとユニットごと変更扱いになります。
      # HTTPの入口を設定の適用の間ずっと止めておかずに、適用の後に再起動させます。
      stopIfChanged = false;
    };
    services.caddy = {
      # Caddyのadmin APIは既定で`localhost:2019`に無認証で開く。
      # loadエンドポイントへPOSTすれば設定を丸ごと差し替えられるので、
      # 同じホストで動く任意のプロセスが、
      # 任意のバックエンドへのプロキシやファイル配信を仕込めてしまう。
      # ブラウザや各種ツールがローカルで動くデスクトップでは特に露出が大きい。
      #
      # 設定は全て静的なので機能としては切ってしまっても困らないが、
      # `admin off`にすると`services.caddy.enableReload`が使う`caddy reload`も動かなくなり、
      # 設定変更のたびにCaddyの再起動が必要になる。
      # UNIXソケットへ移せばreloadを保ったままアクセス元を絞れる。
      # Caddyが作るソケットの既定のパーミッションは`0200`なので、
      # caddyユーザとroot以外は接続できない。
      # `caddy reload`は`--address`を省くと設定ファイルからadminのアドレスを読むため、
      # NixOSモジュールが組み立てる`ExecReload`はそのままで通る。
      #
      # スラッシュが2つ並ぶのはタイプミスではない。
      # `unix/`がCaddyのネットワークアドレス記法のプレフィックスで、
      # 続く`/run/caddy/admin.sock`が絶対パスなので重なる。
      # 1つに減らすと`/run`が相対パス扱いになり待ち受け先が変わる。
      #
      # `globalConfig`は`types.lines`なので他のモジュールの定義と連結される。
      # 他所でadminを書くとCaddyfileの中でadminが重複定義になる。
      globalConfig = ''
        admin unix//run/caddy/admin.sock
      '';
      # 死活監視用のエンドポイント。
      # Caddyには`/health`のようなヘルスチェック専用のエンドポイントが公式には存在せず、
      # admin APIの`/config/`を叩くのが慣習的な代用になっていますが、
      # あれは設定を返すAPIであってHTTPリスナが実際に応答できるかは分かりません。
      # admin APIはUNIXソケットにしていてTCPから叩けないこともあり、
      # 公式ドキュメントが案内している`respond`で自前のエンドポイントを立てます。
      # https://caddyserver.com/docs/caddyfile/directives/respond
      #
      # `:2020`はadmin APIの既定の`2019`の隣というだけの番号です。
      # Caddyはホスト名を書いたサイトを自動HTTPSの対象にして、
      # `localhost`でもlocal CAの証明書でHTTPSにしてしまうため、
      # ポートだけを書いて`bind`でIPv6のloopbackの`::1`に限定し、
      # 同じホストの監視エージェントからのみ届くようにします。
      virtualHosts.":2020".extraConfig = ''
        bind [::1]
        respond /health 200
      '';
    };
    # `caddy validate`など
    environment.systemPackages = [ config.services.caddy.package ];
  };
}
