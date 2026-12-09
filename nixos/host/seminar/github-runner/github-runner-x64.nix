/**
  GitHub ActionsのセルフホステッドランナをNixOSのコンテナで動かします。

  ランナの中ではリポジトリのワークフローが持ち込んだコードが動きます。
  動かすのは自分のリポジトリへコミットされたものだけなので、
  隔離は仮想マシンではなくコンテナにしています。
  microVMで動かしていた頃は、VMの中に別のnix-daemonとストアの層を持たせていて、
  細かいI/Oが遅く、デバッグと運用も重くなっていました。

  コンテナの定型は`nixos/native-linux/container-template.nix`が、
  ホスト側のユニットのハードニングは`nixos/native-linux/container-hardening.nix`が足します。
  ここにはランナに固有のことだけを書きます。

  # 隔離

  - ユーザ名前空間は`privateUsers = "pick"`のままです。
    コンテナの中のrootも、ジョブを動かす`github-runner`も、ホストでは権限の無いUIDです
  - ホストのnix-daemonの`trusted-users`には入れません。下の「ストア」に書いています
  - 出口はインターネットだけです。
    コンテナからの転送は`local.machineEgress`が絞ります。
    ジョブがホストのnix-daemonに頼んだビルドの出口は`build-egress.nix`が絞ります
  - GitHubへ登録するための権限は、1時間で切れる登録トークンだけを渡します。
    トークンを発行するPATはホストのrootだけが持ちます
  - コンテナの全てのプロセスに`NoNewPrivileges`が掛かるので、
    ジョブは中でsetuidのプログラムを使ってもrootになれません

  # ストア

  nixpkgsのコンテナのモジュールの仕組みをそのまま使います。
  コンテナにはホストの`/nix/store`が読み取り専用で、
  ホストのnix-daemonのソケットと一緒に渡されます。
  コンテナの中にnix-daemonは無く、ジョブのNixはホストのnix-daemonへ繋いで、
  ビルドも取得もホストのnix-daemonがホストのストアへ行います。

  `pick`が割り当てるUIDはホストに居ないユーザなので、
  ホストのnix-daemonはジョブを信頼されないクライアントとして扱います。
  以前のコンテナはUIDを分離せず、
  ランナのユーザをホストのnix-daemonの`trusted-users`に入れていました。
  これはジョブにホストのrootを渡すのと変わりません。

  信頼されないので、ジョブは`post-build-hook`を設定できず、
  ホストが持っていないsubstituterを足すこともできません。
  コンテナの中のNixへ渡す設定は`github-runner-share.nix`の`ciNixSettings`に書いています。
  ジョブが何もしなくても、ホストのnix-daemonがビルドしたものは、
  ホスト自身の`post-build-hook`がniks3-privateへ登録します(`nixos/core/niks3.nix`)。

  ストアを共有する代わりに、ジョブへ以下を許しています。

  - ホストの`/nix/store`にあるものは全て読めます。
    ホストや他のリポジトリのジョブがビルドしたものも、秘密でないものとして扱います
  - ホストのsubstituterにあるものは、ストアパスを知っていれば取得させて読めます。
    読むのに認証が要るniks3-privateも、ホストのnix-daemonが認証して取ってくるので含まれます。
    取得したものを`./check.sh`の登録の経路でniks3-publicへ写すこともできます

  どちらも、動かすのが自分のリポジトリへコミットされたものだけなので受け入れています。
  接続元ごとにsubstituterを絞る設定はnix-daemonに無く、
  塞ぐにはniks3-privateの認証を持たないnix-daemonをランナ専用に動かす必要があります。

  ビルドはホストのnix-daemonの側で動くので、下のCPUとメモリの制限には入りません。
  制限に入るのは、ランナと評価のプロセスです。

  ジョブが`--out-link`で作るGCのルートは、ホストからは辿れないので効きません。
  リンクの先がコンテナの中のパスで、ホストには無いためです。
  ビルドの途中の成果物は、繋いでいる間はホストのnix-daemonが守ります。
  ホストのGCは負荷が高い間は始まらないので(`pkgs/nix-store-maintenance/module.nix`)、
  ジョブの途中で成果物が消えることは稀で、そのための仕組みは持たずに割り切ります。
*/
{
  pkgs,
  lib,
  config,
  hardening,
  githubActionsRunnerPackages,
  githubRunnerShare,
  ...
}:
let
  inherit (githubRunnerShare)
    selfHostRunnerPackages
    jobStartedHook
    registrationTokenBroker
    users
    ciNixSettings
    ;
  # cdn.ncaq.netのランナへ渡すステージングのディレクトリ。
  cdnDeployRoot = config.services.cdn-ncaq-net-sync.deployRoot;
  # リポジトリごとのランナのコンテナの定義。
  # attr名がそのままコンテナの名前になります。
  # IPアドレスは`machineAddresses`の同名のエントリを参照するため、
  # コンテナを追加する時は`machine-mapping.nix`にも同名のエントリが必要です。
  runnerContainerDefs = {
    github-runner-dotfiles-x64 = {
      basename = "dotfiles-x64";
      # 同時に動かすジョブを1つに絞ります。
      # ジョブごとに評価が十数GiBを使い、
      # ビルドとブートテストのVMはホストのnix-daemonの側で、下の制限の外で動きます。
      # ジョブが重なるとその分だけホストのメモリを使うので、後の方を待たせます。
      runnerNum = 1;
      url = "https://github.com/ncaq/dotfiles";
      cpuThreads = config.local.cpuBudgetThreads;
      # `./check.sh`が評価のワーカを4つにする大きさにしています。
      # 本体の`pkgs/dotfiles-check`はこの上限の半分を評価の予算にして、ワーカ1つあたりの3400MiBで割ります。
      # 残りの半分は、予算を越えて膨らむ評価と、ランナやキャッシュへの登録のプロセスのための余裕です。
      # ワーカ4つで`ciJobs`を処理したジョブのピークは、コンテナ全体の実測で16.3GiBでした。
      # ホストのメモリを確保しておくわけではありません。
      memoryGiB = 32;
    };
    github-runner-cdn-ncaq-net-x64 = {
      basename = "cdn-ncaq-net-x64";
      runnerNum = 1; # デプロイジョブは軽量なので1つで十分です。
      url = "https://github.com/ncaq/cdn.ncaq.net";
      cpuThreads = 4;
      memoryGiB = 8;
      extraIdmapBindMounts = {
        # cdn.ncaq.netのデプロイのステージング。
        # ランナ上のワークフローがrsyncで書き込み、
        # ホストの同期のサービスが配信ディレクトリへ写します(cdn.nix参照)。
        #
        # idmapで渡すので、コンテナの`github-runner`が書いたファイルは、
        # ホストでも同じ数値のUIDの`github-runner`の所有になります。
        # ステージングはホストのrootの所有で、
        # ジョブが書けるのは中の`public`と書き終えた印だけです。
        # ジョブは`public`をシンボリックリンクへ差し替えられません。
        ${cdnDeployRoot} = {
          hostPath = cdnDeployRoot;
          isReadOnly = false;
        };
      };
      # github-runnersモジュールは`ProtectSystem=strict`でサービスを強化するため、
      # 書き込みで渡しても`ReadWritePaths`に含まれないパスへは書き込めません。
      extraServiceOverrides.ReadWritePaths = [ cdnDeployRoot ];
    };
  };
  # GitHubのAPIで使う`OWNER/REPO`の形のリポジトリ名。
  repositoryOf = def: lib.removePrefix "https://github.com/" def.url;
  # コンテナの中のランナがGitHubに登録される名前。
  runnerNamesOf =
    { basename, runnerNum, ... }:
    builtins.genList (number: "${basename}-${toString number}") runnerNum;
  # 登録トークンを発行するホスト側のサービスの名前。
  tokenServiceOf = name: "${name}-registration-token";
  # 登録トークンを置くホスト側のディレクトリ。
  # サービスの`RuntimeDirectory`として作られます。
  tokenDirOf = name: "/run/${tokenServiceOf name}";
  # 登録トークンのディレクトリをコンテナの中で見せる場所。
  tokenMount = "/run/runner-registration-token";
  # systemdのメモリの上限の書き方。
  gibibytes = number: "${toString number}G";
  # GitHub Actionsのランナのコンテナを生成する関数。
  mkRunnerContainer =
    name:
    {
      # ランナ名の基礎となる名前。
      basename,
      # GitHub Actionsランナの並列数。
      runnerNum,
      # リポジトリのURL。
      url,
      # ランナ1つのジョブが使えるメモリの上限(GiB)。
      memoryGiB,
      # 追加で渡すホストのディレクトリ。`local.idmapBindMounts`の形です。
      extraIdmapBindMounts ? { },
      # 各ランナのサービスへ足す`serviceConfig`。
      extraServiceOverrides ? { },
      ...
    }:
    {
      # コンテナの構成にはホストの`specialArgs`が渡らないので、コンテナの中のモジュールが使うものを渡します。
      specialArgs = { inherit hardening; };
      # 設定の適用では再起動しません。
      # 既定ではコンテナの中身が変わる適用のたびに再起動されて、実行中のジョブが殺されます。
      # nixpkgsの更新でもランナのパッケージの変更でも中身は変わります。
      # 強制終了されたランナは、前のセッションが切れるまで登録にも失敗し続けます。
      # 新しい構成は、ジョブが動いていない時に手で`container@`を再起動すると反映されます。
      restartIfChanged = false;
      local.idmapBindMounts = {
        # ホスト側で発行した登録トークンの置き場所。
        # トークンはrenameで置き換えられるので、
        # ファイルではなくディレクトリを渡して更新が見えるようにします。
        # ディレクトリはホストのrootだけが読めるので、
        # コンテナのrootから読めるようにidmapで渡します。
        ${tokenMount}.hostPath = tokenDirOf name;
      }
      // extraIdmapBindMounts;
      config = {
        imports = [ ./rerun-with-backoff.nix ];
        # 上流のモジュールはephemeralなランナを`Restart=on-success`にするので、
        # 失敗で終わったランナは、コンテナを再起動するまで登録が消えたままになります。
        # 実際に止まったのは、ジョブがOOMで殺された時と、
        # 強制終了された後に前のセッションと衝突して終了コード1で終わった時です。
        #
        # 上流が成功だけにしているのは、公式のラッパが終了コード1を再試行しないのに揃っているだけです。
        # 公式が再試行しないのは、登録を保持するランナは同じ認証情報で起動し直しても直らないからです。
        # ephemeralなランナは起動のたびに登録からやり直すので、起動し直せば直ります。
        local.rerunWithBackoff = map (runnerName: "github-runner-${runnerName}") (runnerNamesOf {
          inherit basename runnerNum;
        });
        inherit users;
        nix.settings = ciNixSettings;
        networking = {
          # niks3-publicとGarageへは、公開DNSで引いてCloudflare Tunnelを往復するのではなく、
          # 同じサーバ上のCaddyへ直接繋ぎます。
          # ジョブがキャッシュへ登録する量は多いので、同じサーバの中で済むものを外へ往復させるのは無駄です。
          # 向ける名前とアドレスは`caddy.nix`が持っていて、
          # Caddyの待ち受けとホストのfirewallの許可も同じ定義から組み立てます。
          hosts = config.local.caddyMachineHosts.${name};
          # CIジョブ中にリッスンするため全許可。
          # コンテナへ届く通信はホスト側で絞っています。
          firewall.enable = false;
        };
        services.github-runners =
          let
            args = { inherit pkgs; };
            extraPkgs = (githubActionsRunnerPackages args).all ++ selfHostRunnerPackages args;
            mkRunner = runnerName: {
              name = runnerName;
              value = {
                enable = true;
                ephemeral = true;
                replace = true;
                user = "github-runner";
                group = "github-runner";
                extraLabels = [ "NixOS" ];
                extraPackages = extraPkgs;
                tokenFile = "${tokenMount}/token";
                # 登録トークンには`gh`で始まる接頭辞が無いので`auto`でも判定できますが、
                # PATを渡していないことを明示します。
                tokenType = "registration";
                inherit url;
                extraEnvironment = {
                  ACTIONS_RUNNER_HOOK_JOB_STARTED = jobStartedHook;
                };
                serviceOverrides = {
                  # ジョブのプロセスはこのサービスのcgroupに入ります。
                  # コンテナ全体の上限はコンテナの中からは見えないので、
                  # `./check.sh`が自分のcgroupを辿って読めるように、サービスにも同じ値を掛けます。
                  MemoryMax = gibibytes memoryGiB;
                }
                // extraServiceOverrides;
              };
            };
          in
          builtins.listToAttrs (
            map mkRunner (runnerNamesOf {
              inherit basename runnerNum;
            })
          );
      };
    };
in
{
  containers = lib.mapAttrs mkRunnerContainer runnerContainerDefs;

  local = {
    # Caddyがコンテナの中の名前を向けるためと、
    # Mackerelのチェックがランナの登録を確かめるために読みます。
    # ブートテストがランナのサービスの再起動の設定を確かめるためにも読みます。
    githubRunnerContainers = lib.mapAttrs (_: def: {
      repository = repositoryOf def;
      runnerNames = runnerNamesOf def;
    }) runnerContainerDefs;

    # CIランナの出口はインターネットだけ。
    #
    # ランナの中ではリポジトリのワークフローが持ち込んだコードが動く。
    # 必要な通信先はGitHubやcache.nixos.orgで、どれもインターネットにある。
    # niks3-public.ncaq.netとgarage.ncaq.netだけは、
    # コンテナの`hosts`でvethのホスト側アドレスへ向けてホストのCaddyに繋ぐ。
    # ホスト自身への接続は転送ではなくinputで届くので、ここの許可リストには現れず、
    # `caddy.nix`がvethからの443だけを開けている。
    # Caddyがそのアドレスで受けるのはインターネットにも公開している2つの名前だけなので、
    # ジョブから届くサービスは増えない。
    #
    # 自宅LAN、tailnet、他のコンテナ(forgejoの2222のようにホストでDNATされる経路も含む)に、
    # CIジョブを触らせる理由は無い。
    machineEgress = lib.mapAttrs (_: _: { internet = true; }) runnerContainerDefs;
  };

  systemd = {
    # 登録トークンは1時間で切れます。
    # ephemeralなランナはジョブが終わるたびに登録し直すので、
    # 30分ごとに発行し直して、
    # 置いてあるトークンの残り時間が常に30分以上あるようにします。
    timers = lib.mapAttrs' (
      name: _:
      lib.nameValuePair (tokenServiceOf name) {
        wantedBy = [ "timers.target" ];
        # 発行に失敗した回があっても次の周期で試し直せるように、
        # 前回の起動からの経過ではなく時刻で起動します。
        timerConfig.OnCalendar = "*:0/30";
      }
    ) runnerContainerDefs;

    services = lib.mkMerge [
      (lib.mapAttrs' (
        name: def:
        lib.nameValuePair (tokenServiceOf name) {
          description = "Issue GitHub Actions runner registration token for ${name}";
          requires = [ "sops-install-secrets.service" ];
          after = [
            "sops-install-secrets.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
          # トークンをrootの所有で置くためにrootで動かします。
          # コンテナの中でこれを読むのはgithub-runnersモジュールのrootの処理だけです。
          serviceConfig = hardening.network // {
            Type = "oneshot";
            ExecStart = registrationTokenBroker;
            RuntimeDirectory = tokenServiceOf name;
            RuntimeDirectoryMode = "0700";
            # oneshotは終了すると停止扱いになるので、
            # 発行したトークンが消えないように残します。
            RuntimeDirectoryPreserve = true;
          };
          environment = {
            GITHUB_RUNNER_REGISTRATION_TOKEN_REPOSITORY = repositoryOf def;
            GITHUB_RUNNER_REGISTRATION_TOKEN_API = "https://api.github.com";
            GITHUB_RUNNER_REGISTRATION_TOKEN_ACCESS_TOKEN_FILE =
              config.sops.secrets."runner-registration-pat".path;
          };
        }
      ) runnerContainerDefs)

      (lib.mapAttrs' (
        name: def:
        lib.nameValuePair "container@${name}" {
          # 渡すディレクトリと最初の登録トークンが、
          # コンテナの起動より前に用意されている必要があります。
          requires = [ "${tokenServiceOf name}.service" ];
          after = [ "${tokenServiceOf name}.service" ];
          serviceConfig = {
            # CIジョブがホストのリソースを過剰に消費しないよう制限します。
            # ビルドはホストのnix-daemonの側で動くので、ここには入りません。
            # CPUQuotaはスレッド数×100%で指定する必要があります。
            CPUQuota = "${toString (def.cpuThreads * 100)}%";
            # ランナのサービスごとの上限を、コンテナ全体でも越えられないようにします。
            MemoryMax = gibibytes (def.memoryGiB * def.runnerNum);
          };
        }
      ) runnerContainerDefs)
    ];
  };
}
