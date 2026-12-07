{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:
let
  # セルフホステッドランナに固有で入っていて欲しいパッケージリスト。
  selfHostRunnerPackages =
    { pkgs, ... }:
    with pkgs;
    [
      cachix
      inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system}.niks3
    ];
  # runnerが使うTypeScriptコードをビルドしてGitHub Actionsで利用できるようにします。
  # 吐き出されるコードはピュアなJavaScriptなのでアーキテクチャ非依存です。
  github-runner = pkgs.buildNpmPackage {
    pname = "github-runner";
    version = "0.0.0";
    src = ./.;
    npmDeps = pkgs.importNpmLock { npmRoot = ./.; };
    inherit (pkgs.importNpmLock) npmConfigHook;
    dontNpmInstall = true;
    installPhase = ''
      runHook preInstall
      cp -r dist $out
      runHook postInstall
    '';
  };
  # ジョブ開始フックを実行する`.sh`ラッパ。
  # `ACTIONS_RUNNER_HOOK_JOB_STARTED`に`.js`を直接指定すると、
  # github-runner 2.334.0では`.js`フックのセットアップが、
  # .NET由来のパスエラー("Second path fragment must not be a drive or UNC name")で失敗します。
  # GitHubが公式にサポートするフック形式は`.sh`と`.ps1`のみなので、
  # nixpkgsのnodeでjsを実行する`.sh`ラッパ経由で呼び出します。
  # これによりランナ内蔵nodeのパス解決にも依存しなくなります。
  jobStartedHook = lib.getExe (
    pkgs.writeShellApplication {
      name = "job-started-hook.sh";
      runtimeInputs = with pkgs; [ nodejs ];
      text = ''exec node ${github-runner}/job-started-hook.js "$@"'';
    }
  );
  # リポジトリの管理権限を持つPATで、
  # 1時間で切れるランナの登録トークンを発行してファイルに置きます。
  # PATはホストのrootだけが持ち、
  # コンテナにはランナの登録にしか使えない登録トークンだけを渡すための仲介です。
  # 環境変数の意味は、
  # `pkgs/github-runner-registration-token/src/GithubRunnerRegistrationToken/Config.hs`に書いてあります。
  registrationTokenBroker = lib.getExe pkgs.github-runner-registration-token;
  # ランナのコンテナとホストで統一されたユーザ値を使います。
  user = config.serviceUser.github-runner;
  # ユーザとグループ定義。
  # ランナのコンテナは渡されたホストのディレクトリへ書き込むことがあります。
  # idmapで渡すディレクトリはUIDとGIDがホストとコンテナで同じ数値に見えるので、
  # ホストの側の所有者と合うように明示的に定義します。
  users = {
    users.github-runner = {
      isSystemUser = true;
      group = "github-runner";
      inherit (user) uid;
    };
    groups.github-runner.gid = user.gid;
  };
  # ランナのコンテナの中のNixに渡す設定。
  #
  # コンテナの中にnix-daemonは無く、ジョブのNixはホストのnix-daemonへ繋ぎます。
  # ビルドや取得のやり方を決めるのはホストのnix-daemonの設定で、
  # コンテナの`nix.conf`に書いたものは、下に挙げるものを除いてホストのnix-daemonへ送られません。
  # ホストのnix-daemonはジョブを信頼しないので、
  # ジョブがコマンドラインや自分の設定ファイルで上書きしても、ほとんどは無視されます。
  #
  # `trusted-users`は渡しません。
  # 信頼するかを決めるのはホストのnix-daemonで、ここに書いても信頼されません。
  # 書くとジョブの側の道具が信頼されていると誤って判断して、
  # 黙って無視される`post-build-hook`でキャッシュへ登録しようとします。
  ciNixSettings = {
    inherit (config.nix.settings)
      # `flake.nix`の設定を確認無しで読みます。
      # 信頼されないと使えない設定は、ホストのnix-daemonが無視します。
      accept-flake-config
      # ビルドの並列度は、信頼されなくてもクライアントの値がホストのnix-daemonで使われます。
      # `nix-fast-build`は、同時にビルドする属性の数の既定値にも`max-jobs`を使います。
      cores
      max-jobs
      experimental-features
      # ジョブの側の設定がsubstituterを足すと、クライアントは足した後の一覧の全体を送ります。
      # 信頼されないクライアントから受け取った一覧は、
      # ホストのnix-daemonが自分も持っているものだけに絞って、その接続で使う一覧にします。
      # コンテナの一覧が既定のcache.nixos.orgだけだと、
      # ホストが優先して使っているniks3-privateなどを取りに行かなくなるので、ホストと同じ一覧にしておきます。
      #
      # ここから外しても、ジョブがniks3-privateから取得できることは変わりません。
      # ジョブは一覧を自分で足せて、認証はホストのnix-daemonが持っているためです。
      # 受け入れている理由は`github-runner-x64.nix`の冒頭に書いています。
      substituters
      ;
  };
in
{
  # 共有定義を他のランナモジュールから利用可能にします。
  _module.args.githubRunnerShare = {
    inherit
      selfHostRunnerPackages
      jobStartedHook
      registrationTokenBroker
      users
      ciNixSettings
      ;
  };

  # ホストにも同じユーザを置きます。
  # ランナのコンテナへ渡すディレクトリの所有者として使います。
  # ホストのnix-daemonの`trusted-users`には入れません。
  inherit users;

  sops = {
    secrets = {
      # ランナの登録トークンを発行するためのPAT。
      # リポジトリの`Administration: Read and write`を持つfine-grained PATです。
      # ホストの`registrationTokenBroker`だけが読み、
      # ランナのコンテナには渡しません。
      "runner-registration-pat" = {
        sopsFile = ../../../../secrets/seminar/github-runner.yaml;
        # 暗号化したファイルのキーは、PATをランナの隔離環境へ渡していた頃の名前のままです。
        key = "runner-registration-token";
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };
  };
}
