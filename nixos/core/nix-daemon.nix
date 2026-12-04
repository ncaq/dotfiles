{
  config,
  inputs,
  localLib,
  ...
}:
{
  # 現在デプロイされている構成を、編集可能な作業ツリーに依存せず再評価できるようにします。
  environment.etc."nixos-flake".source = inputs.self.outPath;

  nix = {
    settings = {
      experimental-features = [
        # 下の`auto-allocate-uids`の設定を使えるようにします。
        "auto-allocate-uids"
        # uidの範囲を持つビルドはcgroupの中で動かす決まりなので、
        # 下の`uid-range`を提供するために要ります。
        "cgroups"
        # このリポジトリの前提であるNix Flakesと、それを扱う`nix`コマンドです。
        "flakes"
        "nix-command"
      ];
      # ビルドに使うuidを、`nixbld`のユーザからではなく動的に割り当てます。
      # 下の`uid-range`が求めるuidの範囲は、この方法でしか割り当てられません。
      # コンテナを使わない普通のビルドも、動的に割り当てたuidで動くようになります。
      auto-allocate-uids = true;
      # NixOS Testのマシンを、QEMUのVMではなくsystemd-nspawnのコンテナ(`containers`)で動かせるようにします。
      # コンテナはビルドのサンドボックスの中で起動するので、
      # サンドボックスの中にrootを含むuidの範囲が要ります。
      # テストのderivationはそれを`uid-range`という機能として要求するので、
      # このデーモンが提供できると宣言します。
      # クライアントからの`--option`では受け付けられず、デーモンの設定に書く必要があります。
      # 必要な設定はNixOSのマニュアルの"Running Tests"の"System Requirements"に書いてあります。
      extra-system-features = [ "uid-range" ];
      substituters = [
        "https://cache.nixos.org/"
        "https://niks3-public.ncaq.net/"
        # tailnet経由のniks3-privateの方が高速なため、
        # `services.niks3.priority`でniks3-publicより高優先にしています。
        # 公開する側の`nixos/host/seminar/niks3-private.nix`と同じ定義からURLを組み立てます。
        (localLib.niks3PrivateTailscaleUrl config.local.tailscale.tailnet)
        "https://ncaq.cachix.org/"
        "https://nix-community.cachix.org/"
      ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "niks3-public.ncaq.net-1:e/B9GomqDchMBmx3IW/TMQDF8sjUCQzEofKhpehXl04="
        "niks3-private.ncaq.net-1:YWkzGum1FwpNpWndvuWOrTFCFtDRAYLWFCeH9h78/u0="
        "ncaq.cachix.org-1:XF346GXI2n77SB5Yzqwhdfo7r0nFcZBaHsiiMOEljiE="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
      # seminarで自分がホスティングしているniks3が落ちていても、
      # ビルドが極端に遅くならないようにします。
      # Nixは失敗したHTTPのsubstituterをしばらく無効化して問い合わせを飛ばしますが、
      # その無効化は`fallback`が有効な時しか働きません。
      # 無効だと問い合わせるパスごとに落ちているsubstituterへ再試行を繰り返します。
      # 副作用としてsubstituteに失敗した時にローカルでのビルドへ黙って切り替わりますが、
      # `cache.nixos.org`まで落ちることは稀なので許容します。
      # 関連: [自分でホスティングしているsubstituterが落ちていると再試行を繰り返してビルドが極端に遅くなる · Issue #1932 · ncaq/dotfiles](https://github.com/ncaq/dotfiles/issues/1932)
      fallback = true;
      cores = 0; # `make -j$NIX_BUILD_CORES`のようにコンパイルの並列度に使われます。0だと全コア。
      # Nixが同時に実行するビルド(derivation)の数。
      # `nix-fast-build`は、同時にビルドする属性の数の既定値にもこれを使います。
      # `ciJobs`にはブートテストが3つあり、先頭で評価されて枠を取ります。
      # 3だとVMを起動して時間のかかるブートテストが枠を全て占めて、
      # 評価が済んだ他の属性が、ビルド済みかを確かめるだけのものまで枠が空くのを待ちました。
      # ブートテストが走っている間も他の属性を進められるように、その倍にしています。
      max-jobs = 6;
      # ビルドの途中でストアのファイルシステムの空きがこれを下回ると、
      # その場でGCして空きを取り戻します。
      # ホストのストアが埋まりきって、ホストが完全に立ち往生するのを防ぐためのものです。
      # 定期のGC(`nix-store-maintenance.nix`)は負荷が高い日には見送られます。
      # 定期のGCまで待っていると大きなビルドで埋まりきってしまう事態への緊急用なので、
      # ディスクの容量に関わらず固定値にしています。
      # 見ているのはホストのファイルシステムの空きだけです。
      # GitHub ActionsのランナのVMの書き込み用の層のような、
      # VMの中の空きを取り戻すものではありません。
      # このGCはnix-daemonの中で動くので、
      # 定期のGCと違って、ストアを共有しているVMを先に止めません。
      # VMが使っているパスが消えてランナのVMが動かなくなることはありえますが、
      # 緊急用なので許容します。
      # `max-free`は既定のままにして、
      # 定期のGCと同じく不要なものを全て消します。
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
    # 関連: [Specify access token via file · Issue #6536 · NixOS/nix](https://github.com/NixOS/nix/issues/6536)
    extraOptions = ''
      !include ${config.sops.templates."github-nix-avoid-rate-limit-token.conf".path}
    '';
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
  # なおトークンを更新した場合は、
  # nix-daemonを再起動するまで古い値が使われ続けます。
  # `restartUnits`で自動再起動させると、
  # `nixos-rebuild`の最中にそれ自身が使っているdaemonを落としてしまうため設定しません。
  systemd.services.nix-daemon.serviceConfig.EnvironmentFile = "-${
    config.sops.templates."nix-daemon-huggingface-token.env".path
  }";

  sops = {
    templates = {
      # nix.confのfragmentを生成することでクライアント側にも読める設定ファイルにします。
      # 自分のアカウントだけのFine-grained personal access tokensで、
      # Fine-grainedの最小限の権限であるPublic Repository権限だけを持ちます。
      # 万が一漏れても大した問題はないので、
      # 権限は緩めで問題ありません。
      "github-nix-avoid-rate-limit-token.conf" = {
        content = ''
          access-tokens = github.com=${config.sops.placeholder."github-nix-avoid-rate-limit-token"}
        '';
        owner = "root";
        group = "wheel"; # 信頼できるとしたユーザも読めるようにしておきます。
        mode = "0440"; # グループ所属のユーザも読み取れます。
      };
      # nix-daemonのsystemdサービスに読ませる環境変数ファイルです。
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
