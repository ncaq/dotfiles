{
  pkgs,
  lib,
  config,
  hardening,
  ...
}:
let
  # 分単位で指定する標準的なチェックの間隔。
  check_interval = 3;
  # 標準的なチェックの連続失敗の上限。
  # どのサービスもリビルドが入ったりして再起動した時に一瞬停止するのは避けられないため、
  # 1回の失敗は許容します。
  # この自宅サーバでダウン時間ゼロを達成する気は基本的にありません。
  # なのでブルーグリーンデプロイメントなどは行いません。
  max_check_attempts = 2;
  # チェックのコマンドはなるべく自前で書かずに、既にあるものを使います。
  # Mackerel公式の`pkgs/go-check-plugins`と、
  # 終了コードの決まりが同じNagios向けのプラグインです。
  #
  # 引数の並びから、標準的な間隔と失敗の上限のチェックを作ります。
  # コマンドは`sh -c`で実行されるので、引数を引用して1つの文字列にします。
  mkCheck = args: {
    command = lib.escapeShellArgs args;
    inherit
      check_interval
      max_check_attempts
      ;
  };
  # systemdのユニットがactiveであることのチェック。
  # `--state`を渡さないと、止まっているユニットも正常として扱われます。
  # `--no-startup-time`を渡さないと、ホストの起動にかかった時間も検査されます。
  # 60秒より長いと警告、120秒より長いと異常になり、ユニットの状態は関係ありません。
  # `systemctl`は`mackerel-agent`のユニットの`PATH`から探されます。
  # ユニットの状態はD-Bus越しに読むだけなので、rootでなくても読めます。
  systemdUnitCheck =
    unit:
    mkCheck [
      (lib.getExe pkgs.nagiosPlugins.check_systemd)
      "--unit"
      unit
      "--state"
      "active"
      "--no-startup-time"
      "--no-performance-data"
    ];
  # HTTPの応答のチェック。
  # `check-http`は既定で3xxまでを正常、4xxを警告、5xxと接続の失敗を異常にします。
  # リダイレクトは辿って、辿った先のステータスで判定します。
  # ここでは4xxも異常にしておき、
  # 変えたいチェックだけ`statuses`で読み替えます。
  httpCheck =
    {
      url,
      statuses ? [ "400-499=critical" ],
      extraArgs ? [ ],
    }:
    mkCheck (
      [
        (lib.getExe' pkgs.go-check-plugins "check-http")
        "--url"
        url
        "--timeout"
        "3"
      ]
      ++ lib.concatMap (status: [
        "--status"
        status
      ]) statuses
      ++ extraArgs
    );
  # Cloudflareのエッジが配っている証明書の残り日数のチェック。
  # 更新はCloudflareが自動で行い、期限の24時間前まで試み続けます。
  # 途中の検証の失敗は再試行で解消するのが普通なので見ずに、
  # 更新が進まないまま期限が近付いたことだけを見ます。
  # 更新が始まるのは90日の証明書なら期限の30日前で、
  # 実際に配られている60日の証明書については書かれていません。
  # 正常な更新の前に警告が出るようなら、閾値を下げます。
  # https://developers.cloudflare.com/ssl/reference/certificate-validity-periods/
  # 繋がらない時と証明書の検証に失敗した時も異常になります。
  certificateCheck =
    host:
    mkCheck [
      (lib.getExe' pkgs.go-check-plugins "check-ssl-cert")
      "--host"
      host
      "--warning"
      "14"
      "--critical"
      "7"
    ]
    // {
      # 日単位でしか変わらない値なので、エージェントが許す最長の間隔にします。
      check_interval = 60;
    };
  # GitHub Actionsのランナのチェック。
  # APIはランナの一覧を読むだけのPATで読みます。
  # 登録トークンを発行するPATは書き込みの権限を持つので使い回しません。
  githubRunnerCheck =
    { name, label }:
    let
      container = config.local.githubRunnerContainers.${name};
    in
    mkCheck (
      [
        (lib.getExe pkgs.mackerel-check-github-runner)
        "--label"
        label
        "--token-file"
        config.sops.secrets."github-runner-read-pat".path
        "--repository"
        container.repository
      ]
      ++ lib.concatMap (runner: [
        "--runner"
        runner
      ]) container.runnerNames
    );
in
{
  # ホスト情報のファイルシステムの欄はデバイス名がキーなので、
  # 1つのデバイス名に見せられるマウント先は1つだけです。
  # btrfsのサブボリュームやtmpfsは`df`に同じデバイス名で何行も出て、
  # 上流は最後に出た行を残すので、
  # ルートのマウント先が`/`ではなく`/var/tmp`などになります。
  # 最も短いマウント先を残すパッチを当てます。
  # メトリクスの名前と値は変わりません。
  #
  # 上流のmasterに当たるように書いたパッチで、
  # 上流に取り込まれた版にnixpkgsが上がるとパッチが当たらずビルドが失敗するので、
  # その時に消します。
  # 上流モジュールはパッケージを差し替えるオプションを持たないので、overlayで差し替えます。
  nixpkgs.overlays = [
    (_final: prev: {
      mackerel-agent = prev.mackerel-agent.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./mackerel-agent-shortest-mount.patch ];
      });
    })
  ];
  services.mackerel-agent = {
    enable = true;
    apiKeyFile = config.sops.templates."mackerel-api-key.conf".path;
    settings = {
      # 上流モジュールの既定は`poweroff`で、
      # エージェントが止まるたびにホストのステータスを`poweroff`に変えます。
      # エージェントは止まった理由を区別しないので、
      # 設定の適用で再起動しただけでも電源断として通知されます。
      # 上流モジュールの型は空を許さないので、
      # 起動時と同じ`working`を送らせてステータスを変えないようにします。
      # 本当に電源が落ちた時は死活監視で気付きます。
      host_status.on_stop = "working";
      # disk I/Oメトリクスを物理ディスク単位だけに絞ってノイズを削減する。
      # この正規表現はデバイス名に部分一致したものを収集対象から除外する。
      # 残したいのはNVMeとHDDの物理ディスク全体のI/Oだけ。
      # 除外対象は以下の通り。
      # - loop: 中身が空のループバックデバイス。
      # - zram: 圧縮スワップ。物理ディスクアクセスではない。
      # - bcache: HDDをbcache仮想デバイス越しに見たもの。
      #   複数HDDが同一SSDキャッシュを共有しており、
      #   1本のHDDへのI/Oが sd[a-z] -> bcacheN -> bcacheNp1 -> dm-N と多重計上されて増幅する。
      #   物理実体である sd[a-z] だけ残せば各HDDの真のI/Oが分かる。
      # - nvme[0-9]+n[0-9]+p[0-9]+: nvmeのパーティション。親デバイス全体だけ見れば足りる。
      # - sd[a-z][0-9]+: SCSI/SATAディスクのパーティション(現状は無いが将来用)。
      # なおdm-*はmackerel-agentが標準で除外するため明示不要。
      disks.ignore = "loop|zram|bcache|nvme[0-9]+n[0-9]+p[0-9]+|sd[a-z][0-9]+";
      plugin.checks = {
        ssh = systemdUnitCheck "sshd.service";
        # 正常にする条件は、コマンドの側(`pkgs/mackerel-check-tailscale`)に書いています。
        # tailscaledのLocalAPIは、Unixソケットで繋いできたユーザなら誰にでも読み取りを許すので、
        # rootでなくても状態を読めます。
        tailscale = mkCheck [ (lib.getExe pkgs.mackerel-check-tailscale) ] // {
          # 一時的な瞬断で自動復帰するケースが多いため、
          # 失敗を多めに許容します。
          max_check_attempts = 3;
        };
        cloudflared = systemdUnitCheck "cloudflared-tunnel-seminar.service";
        # `nixos/core/caddy.nix`が`::1`限定で立てているヘルスエンドポイント。
        caddy = httpCheck { url = "http://localhost:2020/health"; };
        # smbdはコンテナ内で動いていて、ホストの445番はsystemdのソケットからコンテナへ中継しています(`samba.nix`)。
        # ホストの445番へ繋いでも、ソケットはsystemdが持っているので、
        # コンテナが止まっていても接続そのものは成功してしまいます。
        # smbdが待ち受けていることを見るために、コンテナのアドレスへ直接繋ぎます。
        # SMBは接続しただけではサーバから何も送ってこないので、繋がることだけを見ます。
        samba = mkCheck [
          (lib.getExe' pkgs.go-check-plugins "check-tcp")
          "--hostname"
          "[${config.machineAddresses.samba.guest6}]"
          "--port"
          "445"
          "--timeout"
          "3"
        ];
        # sambaと同じ理由で、コンテナのアドレスへ直接繋ぎます。
        # サーバはモデルを読み込み終えてから待ち受けるので、繋がればモデルも載っています。
        # Wyomingの`describe`を送って応答まで見ることはしません。
        # `check-tcp`は応答を途中までしか読まずに切断するので、
        # サーバがチェックのたびにエラーをログに書きます。
        faster-whisper = mkCheck [
          (lib.getExe' pkgs.go-check-plugins "check-tcp")
          "--hostname"
          "[${config.machineAddresses.faster-whisper.guest6}]"
          "--port"
          (toString config.local.fasterWhisper.port)
          "--timeout"
          "3"
        ];
        # モデルを読み込み終えるまでは503を返します。
        # GPUに載らなければサーバは起動に失敗するので、正常ならGPUで動いています。
        embedding = httpCheck {
          url = "http://[${config.machineAddresses.embedding.guest6}]:${toString config.local.embedding.port}/health";
        };
        # サーバはモデルを読み込み終えてから待ち受けるので、応答すればモデルも載っています。
        irodori = httpCheck {
          url = "http://[${config.machineAddresses.irodori.guest6}]:${toString config.local.irodori.port}/health";
        };
        # サーバはコンテナ内で動いていて、`healthcheck`専用の中継のソケットへ繋ぎます(`postgresql.nix`)。
        # ソケットは`healthcheck`ユーザにだけ繋げるようになっていて、
        # エージェントはそのユーザで動いているので、そのままpeer認証で繋がります。
        # `check-postgresql`はパスワードが空だと接続文字列が崩れてホストの指定が無視されるので、
        # 使われない値を渡しています。
        # 接続の数が70を超えると警告、90を超えると異常になります。
        # 繋がらない時は異常ではなくUNKNOWNを返します。
        postgresql = mkCheck [
          (lib.getExe' pkgs.go-check-plugins "check-postgresql")
          "connection"
          "--host"
          "/run/postgresql-client/healthcheck"
          "--user"
          "healthcheck"
          "--password"
          "unused"
          "--database"
          "healthcheck"
          "--timeout"
          "3"
        ];
        # S3 APIのルートGETはデータ層の過負荷に巻き込まれて遅延しやすいので、
        # admin APIの軽量なlivenessエンドポイント/healthを使います。
        # /healthは認証不要で、quorumを満たせば200、不足すれば503を返します。
        #
        # ここが時々異常になる時は、
        # 未完了のマルチパートアップロードが溜まって、メタデータのGCとIOを取り合っていないかを疑います。
        # niks3が`CreateMultipartUpload`だけを呼んで完了させない不具合(Mic92/niks3#426で修正済み)で、
        # 数万件溜まったことがあります。
        # Garageの`/metrics`で、
        # `CreateMultipartUpload`に対して`UploadPart`と`CompleteMultipartUpload`が伸びているかを見ます。
        # 残骸は`garage bucket cleanup-incomplete-uploads`で手動でも掃除できます。
        garage = httpCheck { url = "http://[${config.machineAddresses.garage.guest6}]:3903/health"; };
        forgejo = httpCheck { url = "http://[${config.machineAddresses.forgejo.guest6}]:8080"; };
        # MCPの`ping`を投げて、結果が返ることを見ます。
        # 前段のCaddyだけでなく、MCPサーバ自身が応答していることを確かめられます。
        # セッション無しで`ping`を受け付けるのは、
        # `mcp-nixos.nix`でステートレスにしているからです。
        # JSON-RPCはエラーも200で返すことがあるので、`result`があることも見ます。
        # `check-http`は二重引用符で始まる値をGoの文字列リテラルとして解釈しようとするので、
        # パターンはキーの先頭の引用符を省いています。
        mcp-nixos = httpCheck {
          url = "http://[${config.machineAddresses.mcp-nixos.guest6}]:8080/mcp";
          extraArgs = [
            "--method"
            "POST"
            "-H"
            "Content-Type: application/json"
            "-H"
            "Accept: application/json, text/event-stream"
            "--body"
            (builtins.toJSON {
              jsonrpc = "2.0";
              id = 1;
              method = "ping";
            })
            "--pattern"
            ''result":''
          ];
        };
        github-runner-dotfiles-x64 = githubRunnerCheck {
          name = "github-runner-dotfiles-x64";
          label = "GitHub Runner x64 dotfiles";
        };
        # Cloudflare Tunnelで公開しているホストは、
        # Universal SSLの`*.ncaq.net`の証明書を共有しているので、1つだけ見れば足ります。
        # `garage.ncaq.net`はこのホストの上ではローカルのCaddyを向いていて(`caddy.nix`)、
        # Cloudflareの証明書を見られないので使えません。
        certificate-universal-ssl = certificateCheck "forgejo.ncaq.net";
        # PagesとR2とAI Searchのカスタムドメインは、
        # Universal SSLとは別の証明書をホストごとに持っています。
        certificate-apex = certificateCheck "ncaq.net";
        certificate-www = certificateCheck "www.ncaq.net";
        certificate-mta-sts = certificateCheck "mta-sts.ncaq.net";
        certificate-cdn = certificateCheck "cdn.ncaq.net";
        certificate-search-for-agents = certificateCheck "search-for-agents.ncaq.net";
      }
      # niks3はルートのGETがread proxyに渡ってS3から`index.html`を取るので、
      # Garageの負荷に巻き込まれますし、
      # readに認証を掛けると401になってしまいます。
      # 認証不要で依存の無いlivenessエンドポイントの/healthを使います。
      # データベースとGarageはそれぞれ上で個別に見ています。
      // lib.mapAttrs (
        _: endpoint: httpCheck { url = "http://${endpoint}/health"; }
      ) config.local.niks3.endpoints;
    };
  };
  systemd.services.mackerel-agent = {
    # APIキーの設定ファイルは秘密情報から作ります。
    # エージェントは`/etc`の設定ファイル越しに読むので、
    # ユニットの文面には秘密情報のパスが現れません。
    # 秘密情報が要ることを依存として宣言します。
    requires = [ "sops-install-secrets.service" ];
    # チェックコマンドのストアパスが設定に入るので、
    # nixpkgsを更新するとほぼ毎回このユニットは変更扱いになります。
    # 既定では設定の適用の最初に止めて最後に起動するので、
    # 適用にかかる時間だけメトリクスが欠けます。
    # 適用の後に再起動させて、欠ける時間を再起動の一瞬にします。
    stopIfChanged = false;
    # rootでは動かさずに、ヘルスチェックのためのユーザ(`healthcheck.nix`)で動かします。
    # 上流モジュールは`runAsRoot`を有効にしなければDynamicUserで動かしますが、
    # PostgreSQLのチェックは`healthcheck`専用の中継のソケットへ繋ぐので、
    # ソケットの所有者とIDを揃えた、IDを固定したユーザが要ります。
    # エージェント自身のメトリクスやホストの情報は`/proc`や`/sys`や`df`から読むので、
    # rootでなくても取れます。
    # 各チェックがrootを要らない理由は、それぞれのチェックに書いています。
    serviceConfig = hardening.network // {
      DynamicUser = lib.mkForce false;
      User = "healthcheck";
      Group = "healthcheck";
      # ホストの情報に載せるネットワークインタフェースの一覧をnetlinkで読みます。
      RestrictAddressFamilies = hardening.network.RestrictAddressFamilies ++ [ "AF_NETLINK" ];
    };
  };
  sops = {
    # 中身はMackerelのAPIキーの文字列だけで、設定ファイルの形は下の`templates`で作ります。
    secrets."mackerel-api-key" = {
      sopsFile = ../../../secrets/seminar/mackerel.yaml;
      key = "api_key";
    };
    # GitHub Actionsのランナの登録を確かめるためのPAT。
    # ランナを置いているリポジトリの`Administration: Read-only`だけを持つfine-grained PATです。
    # チェックはエージェントと同じユーザで動くので、そのユーザだけが読めるようにします。
    secrets."github-runner-read-pat" = {
      sopsFile = ../../../secrets/seminar/mackerel.yaml;
      key = "github_runner_read_pat";
      owner = "healthcheck";
      group = "healthcheck";
      mode = "0400";
    };
    # エージェントが読むので、エージェントのユーザだけが読めるようにします。
    templates."mackerel-api-key.conf" = {
      content = ''
        apikey = "${config.sops.placeholder."mackerel-api-key"}"
      '';
      owner = "healthcheck";
      mode = "0400";
    };
  };
}
