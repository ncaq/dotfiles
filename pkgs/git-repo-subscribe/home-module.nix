{
  lib,
  pkgs,
  config,
  isTermux,
  ...
}:
let
  cfg = config.programs.git-repo-subscribe;
  inherit (pkgs) git-repo-subscribe;
  # 購読するリポジトリ。外したものは設定ファイルにも検査にも含めません。
  repositories = lib.filterAttrs (_: repository: repository.enable) cfg.repositories;

  # ここでは評価時の基本的な誤りだけを検出し、完全な入力検証は実行時のHaskell側で行います。
  gitRemoteType = lib.types.addCheck lib.types.str (
    url:
    builtins.match "^https://[^@/[:space:]]+(/[^[:space:]]*)?$" url != null
    || builtins.match "^file://([^@/[:space:]]+)?/[^[:space:]]*$" url != null
    || builtins.match "^ssh://([^:/@[:space:]]+@)?[^@[:space:]]+$" url != null
  );
  absolutePathType = lib.types.addCheck lib.types.str (
    path:
    let
      components = lib.drop 1 (lib.splitString "/" path);
    in
    lib.hasPrefix "/" path
    && components != [ ]
    && lib.all (component: component != "" && component != "." && component != "..") components
  );
  filterType = lib.types.addCheck lib.types.str (
    filter: filter != "" && builtins.match "^[^[:space:]]+$" filter != null
  );

  repositoryType = lib.types.submodule {
    options = {
      # `repositories`は他のモジュールの値と合わさるので、
      # 共通の設定で足したリポジトリを環境ごとに外せるようにします。
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to subscribe to this repository";
      };

      url = lib.mkOption {
        type = gitRemoteType;
        description = "URL of the Git repository";
        example = "https://github.com/NixOS/nixpkgs.git";
      };

      path = lib.mkOption {
        type = absolutePathType;
        description = "Local worktree path";
        example = "/home/user/Desktop/nixpkgs";
      };

      partialCloneFilter = lib.mkOption {
        type = filterType;
        default = "blob:none";
        description = "Partial clone filter used for the initial clone";
      };
    };
  };

  # 購読する全てのリポジトリを並べた設定ファイル。
  # 形はHaskell側の`GitRepoSubscribe.Config`に書いています。
  configFile = pkgs.writers.writeJSON "git-repo-subscribe.json" {
    repositories = lib.mapAttrs (_: repository: {
      inherit (repository) url path partialCloneFilter;
    }) repositories;
  };
  # 全てのリポジトリを並列に購読するコマンド。
  # 失敗したリポジトリがあっても他の購読は続けて、全てを終えてから失敗で終わります。
  subscribeCommand =
    options: lib.escapeShellArgs ([ (lib.getExe git-repo-subscribe) ] ++ options ++ [ configFile ]);

  repositoryPaths = lib.mapAttrsToList (_: repository: repository.path) repositories;
  haveNestedRepositoryPaths = lib.any (
    path: lib.any (other: path != other && lib.hasPrefix "${path}/" other) repositoryPaths
  ) repositoryPaths;
in
{
  options.programs.git-repo-subscribe = {
    repositories = lib.mkOption {
      type = lib.types.attrsOf repositoryType;
      default = { };
      description = ''
        Git repositories cloned and safely updated by a systemd user service,
        or during activation where the systemd user manager is unavailable.
      '';
    };

    # ユーザのsystemdが動かない環境はTermuxだけではないので、
    # 環境の種類ではなく購読の仕方として選べるようにします。
    subscribeOnActivation = lib.mkOption {
      type = lib.types.bool;
      default = isTermux;
      defaultText = lib.literalExpression "isTermux";
      description = ''
        Whether to subscribe during activation instead of a systemd user service.
        Enable this where the systemd user manager is unavailable.
      '';
    };
  };

  config = lib.mkIf (repositories != { }) (
    lib.mkMerge [
      {
        # 置き場所の重なる購読はHaskell側も設定を読む時に拒否しますが、
        # 適用してから気づくのでは遅いので評価時にも確かめます。
        assertions = [
          {
            assertion = lib.length repositoryPaths == lib.length (lib.unique repositoryPaths);
            message = "programs.git-repo-subscribe.repositories must use unique worktree paths";
          }
          {
            assertion = !haveNestedRepositoryPaths;
            message = "programs.git-repo-subscribe.repositories must not use nested worktree paths";
          }
        ];
      }
      (lib.mkIf (!cfg.subscribeOnActivation) {
        # activationの中で購読するとネットワークの応答を待つ間activationが終わりません。
        # NixOSではboot時のactivationが`systemd-user-sessions.service`より前に走るので、
        # ネットワークが繋がらない場所ではGitのタイムアウトまでディスプレイマネージャの起動が遅れます。
        # ユーザサービスに分離してactivationやGUIの起動と並行に動かします。
        # 切り替え時はsd-switchが`default.target`から引かれる停止中のユニットとして起動します。
        #
        # sd-switchは起動したユニットの起動ジョブが終わるまで待つので、
        # oneshotにすると名前解決を待つ間は切り替えが終わりません。
        # `exec`にしてプロセスを起動した時点で起動ジョブを終わらせ、
        # 切り替えも`default.target`も購読を待たないようにします。
        #
        # ユーザのsystemdからはシステムの`network-online.target`を待てず、
        # 待てたとしてもNetworkManagerは実際に繋がる前にこのtargetへ届かせます。
        # 起動直後に購読すると名前解決に失敗して全て更新を諦めてしまうため、
        # それぞれのリポジトリはリモートのホストの名前が解決できるようになるまで待ってから購読します。
        # 120秒以内に解決できなければ警告を出して、購読はそのまま試みます。
        #
        # 失敗したリポジトリがあればユニットは失敗で終わり、
        # `systemctl --user --failed`で気づけます。
        systemd.user.services.git-repo-subscribe = {
          Unit.Description = "Clone and update subscribed Git repositories";
          Service = {
            Type = "exec";
            ExecStart = subscribeCommand [
              "--resolve-timeout"
              "120"
            ];
          };
          Install.WantedBy = [ "default.target" ];
        };
      })
      (lib.mkIf cfg.subscribeOnActivation {
        # ユーザのsystemdが動作しない環境ではactivationで直接実行します。
        # activationを長く止めないように名前解決は待ちません。
        # 失敗したリポジトリがあってもactivationは止めず、警告を出して続けます。
        # 失敗したリポジトリと理由はコマンドが先に出しています。
        home.activation.subscribeGitRepositories = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          if ! $DRY_RUN_CMD ${subscribeCommand [ ]}; then
            warnEcho "unable to subscribe to some Git repositories; continuing"
          fi
        '';
      })
    ]
  );
}
