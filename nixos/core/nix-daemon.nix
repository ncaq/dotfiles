{
  config,
  localLib,
  ...
}:
{
  nix = {
    settings = {
      experimental-features = [
        # 下の`auto-allocate-uids`の設定を使えるようにします。
        "auto-allocate-uids"
        # uidの範囲を持つビルドはcgroupの中で動かす決まりなので、
        # 下の`uid-range`を提供するために要ります。
        "cgroups"
        # このリポジトリの前提であるNix Flakes。
        "flakes"
        # Nix Flakesを扱う`nix`コマンド。
        "nix-command"
      ];
      # ビルドに使うuidを`nixbld`のユーザからではなく動的に割り当てます。
      # 下の`uid-range`が求めるuidの範囲はこの方法でしか割り当てられません。
      # コンテナを使わない普通のビルドも動的に割り当てたuidで動くようになります。
      auto-allocate-uids = true;
      # NixOS Testのマシンを、
      # QEMUのVMではなくsystemd-nspawnのコンテナ(`containers`)で動かせるようにします。
      extra-system-features = [ "uid-range" ];
      substituters = [
        "https://cache.nixos.org/"
        "https://niks3-public.ncaq.net/"
        # tailnet経由のniks3-privateの方が高速なため、
        # `services.niks3.priority`でniks3-publicより高優先にしています。
        (localLib.niks3PrivateTailscaleUrl config.local.tailscale.tailnet)
        "https://ncaq.cachix.org/"
        "https://nix-community.cachix.org/"
      ];
      # 既定では問い合わせず、
      # flakeの`nixConfig`などで有効にした時だけ使うsubstituterです。
      # ここに載せておくと信頼されないクライアントからも有効にできるので、
      # GitHub Actionsのランナのジョブでも使えます。
      # `./check.sh`の子のnixのプロセスはflakeの`nixConfig`を読まないので、
      # `pkgs/dotfiles-check`が`NIX_CONFIG`で渡しています。
      trusted-substituters = [
        # NixOSのCUDAチームのキャッシュ。
        # unfreeなのでcache.nixos.orgに無いCUDAのパッケージを、
        # `cudaCapabilities`を既定のままにしたものでビルドして載せています。
        # GPUのアーキテクチャを絞ったパッケージはstoreパスが変わるので当たりません。
        # CUDAを使うリポジトリだけが使うものなので、
        # 全てのビルドで問い合わせ先を増やさないように既定には入れず、
        # 使うリポジトリの`nixConfig`で有効にします。
        "https://cache.nixos-cuda.org/"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "niks3-public.ncaq.net-1:e/B9GomqDchMBmx3IW/TMQDF8sjUCQzEofKhpehXl04="
        "niks3-private.ncaq.net-1:YWkzGum1FwpNpWndvuWOrTFCFtDRAYLWFCeH9h78/u0="
        "ncaq.cachix.org-1:XF346GXI2n77SB5Yzqwhdfo7r0nFcZBaHsiiMOEljiE="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        # 信頼されないクライアントが足した公開鍵は無視されるので、
        # `trusted-substituters`のものもここに載せます。
        # 鍵を載せるだけでは問い合わせ先は増えません。
        "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
      ];
      # 一部のキャッシュサーバが落ちていてもビルドが極端に遅くならないようにします。
      # Nixは失敗したHTTPのsubstituterをしばらく無効化して問い合わせを飛ばしますが、
      # その無効化は`fallback`が有効な時しか働きません。
      fallback = true;
      cores = 0; # `make -j$NIX_BUILD_CORES`のようにコンパイルの並列度に使われます。0だと全コア。
      # Nixが同時に実行するビルド(derivation)の数。
      # `nix-fast-build`は、同時にビルドする属性の数の既定値にもこれを使います。
      # `ciJobs`にはブートテストが3つあり、先頭で評価されて枠を取ります。
      # 3だとVMを起動して時間のかかるブートテストが枠を全て占めてしまうので、
      # それより1大きい4にしています。
      max-jobs = 4;
      # ビルドの途中でストアのファイルシステムの空きがこれを下回ると、
      # その場でGCして空きを取り戻します。
      # ホストのストアが埋まりきって、ホストが完全に立ち往生するのを防ぐためのものです。
      # 定期のGCまで待っていると大きなビルドで埋まりきってしまう事態への緊急用です。
      # CIのジョブが後で使うつもりのパスが消えることはありえますが、
      # 緊急用なので許容します。
      min-free = 30 * 1024 * 1024 * 1024;
      accept-flake-config = true;
      trusted-users = [
        "root"
        "@wheel"
      ];
    };
    # nix-daemonにGitHubのアクセストークンを渡します。
    # `nix profile add`などを実行した際のGitHubのAPI rate limitを回避するために有用です。
    # `access-tokens`はクライアントからdaemonに転送されない設定のため、
    # 直接設定する必要があります。
    # nix-daemonはホスト全体で共有されるため、
    # このトークンは全ユーザのビルドに適用されます。
    # 本当は構造化された`access-tokens`フィールドを使いたいけれど、
    # sopsのファイルをパスで読み込ませる方法が分からないため、
    # nix.confのフラグメントをsopsで生成して読み込む方法で回避します。
    extraOptions = ''
      !include ${config.sops.templates."github-nix-avoid-rate-limit-token.conf".path}
    '';
    # `/nix/var/log/nix/drvs`のビルドログはGCでも消えず、既定では永久に溜まり続けます。
    # 測ってみると1ホストあたり約0.5GiBで容量への効果は小さいため、
    # `nix log`で古いログを読める期間を十分に残して、
    # 際限なく増えないようにする程度に留めます。
    # 判断は更新日時だけで行われ、読んでも寿命は延びません。
    buildLogRetention = "365d";
  };

  # fixed-output derivationのビルド環境にHugging Faceのトークンを渡します。
  # `lib/fetch-hugging-face.nix`が`impureEnvVars`で受け取ります。
  # Hugging Faceのレート制限は匿名だとIPアドレス単位でしか枠が無いため、
  # 多数のモデルをまとめて取得すると429で待たされます。
  # 認証するとアカウント単位の枠になり、
  # 制限の値自体も上がります。
  # `-`を付けてシークレットが配置されていなくても起動できるようにします。
  # 通常はsopsの復号が`sysinit.target`より前に完了しますが、
  # 復号に失敗した場合でもnix-daemonが使えなくなるのは避けたいためです。
  # トークンが無くても公開リポジトリのダウンロードは成功します。
  systemd.services.nix-daemon.serviceConfig.EnvironmentFile = "-${
    config.sops.templates."nix-daemon-huggingface-token.env".path
  }";

  sops = {
    templates = {
      # nix.confのfragmentを生成することでクライアント側にも読める設定ファイルにします。
      # 自分のアカウントだけのFine-grained personal access tokensで、
      # Fine-grainedの最小限の権限であるPublic Repository権限だけを持ちます。
      # 万が一漏れても大した問題はありません。
      "github-nix-avoid-rate-limit-token.conf" = {
        content = ''
          access-tokens = github.com=${config.sops.placeholder."github-nix-avoid-rate-limit-token"}
        '';
        owner = "root";
        group = "wheel"; # 信頼できるとしたユーザも読めるようにしておきます。
        mode = "0440"; # グループ所属のユーザも読み取れます。
      };
      "nix-daemon-huggingface-token.env" = {
        content = ''
          HF_TOKEN=${config.sops.placeholder."huggingface/read-only"}
        '';
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };
    secrets = {
      # 最小限の権限で`access-tokens`を設定します。
      # こちらはtemplatesが作れれば良いため、
      # rootさえ読めれば問題ありません。
      "github-nix-avoid-rate-limit-token" = {
        sopsFile = ../../secrets/github-nix-avoid-rate-limit.yaml;
        key = "nix-avoid-rate-limit";
        owner = "root";
        group = "root";
        mode = "0400";
      };
      # `impureEnvVars`で受け取ったトークンは、
      # 同じ変数名を指定した任意のfixed-output derivationから読めます。
      # ダウンロードにしか使わないのでread-onlyのトークンを渡します。
      "huggingface/read-only" = {
        sopsFile = ../../secrets/huggingface.yaml;
        key = "token/read-only";
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };
  };
}
