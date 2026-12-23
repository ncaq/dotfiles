{
  config,
  lib,
  pkgs,
  isTermux,
  ...
}:
let
  cfg = config.sops;
  sops-install-secrets = cfg.package;

  # Termuxでactivationから`sops-install-secrets`を直接実行するためのmanifest。
  # sops-nixのhome-managerモジュールの`manifestFor`を写したものです。
  manifestFor =
    suffix: secrets: templates:
    pkgs.writeTextFile {
      name = "manifest${suffix}.json";
      text = builtins.toJSON {
        secrets = builtins.attrValues secrets;
        templates = builtins.attrValues templates;
        secretsMountPoint = cfg.defaultSecretsMountPoint;
        symlinkPath = cfg.defaultSymlinkPath;
        inherit (cfg) keepGenerations;
        gnupgHome = cfg.gnupg.home;
        inherit (cfg.gnupg) sshKeyPaths;
        ageKeyFile = cfg.age.keyFile;
        ageSshKeyPaths = cfg.age.sshKeyPaths;
        placeholderBySecretName = cfg.placeholder;
        userMode = true;
        logging = {
          keyImport = builtins.elem "keyImport" cfg.log;
          secretChanges = builtins.elem "secretChanges" cfg.log;
        };
      };
    };

  manifest = manifestFor "" cfg.secrets cfg.templates;
in
lib.mkMerge [
  {
    sops.gnupg.home = "${config.home.homeDirectory}/.gnupg";
    # 暗号鍵を持たない環境でシークレットを宣言すると、
    # 評価とビルドは通るのにactivationで復号に失敗してswitch全体が止まります。
    # シークレットを足す時に`capabilities.encrypt`の条件を書き忘れても評価で気付けるようにします。
    assertions = [
      {
        assertion = cfg.secrets == { } || config.local.keyHolder.capabilities.encrypt;
        message = ''
          暗号鍵を持たない環境でsops-nixのシークレットが宣言されています: ${lib.concatStringsSep ", " (lib.attrNames cfg.secrets)}
          シークレットの宣言と、それを参照する宣言を`lib.mkIf config.local.keyHolder.capabilities.encrypt`で囲んでください。
        '';
      }
    ];
  }
  (lib.mkIf (cfg.secrets != { }) {
    # sops-nix home-managerモジュールは`gnupg.home`が設定されていると、
    # pinentryのGUIダイアログを前提として`WantedBy=graphical-session-pre.target`をデフォルトにします。
    # https://github.com/Mic92/sops-nix/pull/346
    # しかし`seminar`のようなヘッドレスサーバではこのtargetに到達せず、
    # サービスが起動しないまま復号済みのシークレットが置かれないため、
    # `default.target`に上書きします。
    # 副鍵にパスフレーズを設定していないためpinentryは不要です。
    # またデスクトップ機でもグラフィカルシェル無しで起動する場合に備えてこの上書きは全ホスト適用します。
    # `WantedBy`はリストなので、`lib.mkForce`を使わないと上流の値と連結されてしまいます。
    #
    # sops-nixモジュールはシークレットが無い時にサービスを定義しませんが、
    # home-managerは属性が1つでもあればユニットを生成するので、
    # 同じ条件で囲まないと`[Install]`だけの壊れたユニットが残ります。
    systemd.user.services.sops-nix.Install.WantedBy = lib.mkForce [ "default.target" ];
  })
  (lib.mkIf isTermux {
    # Termux環境では`$XDG_RUNTIME_DIR`が設定されていないため、
    # シークレットの配置場所を明示的に指定します
    sops.defaultSecretsMountPoint = "${config.xdg.stateHome}/sops-nix/secrets.d";
  })
  (lib.mkIf (isTermux && cfg.secrets != { }) {
    # sops-nixモジュールの`home.activation.sops-nix`は`systemctl`を呼び出しますが、
    # Termux環境ではsystemdが動作しないため、
    # systemdのサービスの代わりにactivation hookで直接`sops-install-secrets`を実行します。
    # `importGpgKeys`への依存を明示しないと、
    # `writeBoundary`直後に`sops-nix`が先行してGPG未準備の状態で復号化が失敗します。
    home.activation.sops-nix = lib.mkForce (
      lib.hm.dag.entryAfter [ "writeBoundary" "importGpgKeys" ] ''
        # Termux環境では`$XDG_RUNTIME_DIR`が設定されていませんが、
        # `sops-install-secrets`は`UserMode`で`$XDG_RUNTIME_DIR`を参照するため、
        # ダミー値を設定します。
        export XDG_RUNTIME_DIR="${cfg.defaultSecretsMountPoint}"
        export SOPS_GPG_EXEC="${cfg.gnupg.package}/bin/gpg"
        $DRY_RUN_CMD ${sops-install-secrets}/bin/sops-install-secrets -ignore-passwd ${manifest}
      ''
    );
  })
]
