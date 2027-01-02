{
  lib,
  config,
  ...
}:
let
  inherit (import ../../key) primaryKeyId;
  inherit (config.services.pass-secret-service) storePath;
  storeRel = lib.removePrefix "${config.home.homeDirectory}/" storePath;
  inherit (config.programs.password-store.settings)
    PASSWORD_STORE_DIR
    PASSWORD_STORE_KEY
    ;
in
# passのストアは暗号鍵が無いと復号できず使い道が無いので、
# 暗号鍵を持つ環境でだけモジュール全体を有効にします。
# 使わないパッケージを取得せずにも済みます。
lib.mkIf config.local.keyHolder.capabilities.encrypt {
  # あくまでメインのパスワードマネージャはKeePassXCです。
  # しかしdbusのAPIに対応したsecret serviceがあると便利なので併用します。
  # プレーンテキストよりはマシだと思います。
  # gnome-keyringではない理由はWSLとの連携が面倒だからです。
  # KeePassXCに繋げない理由はアンロックを意図的に面倒にしているので、
  # 常にアンロックしていることが期待できないからです。
  programs.password-store = {
    enable = true;
    settings = {
      # XDGデータディレクトリ以下にストアを置くため明示的に指定します。
      PASSWORD_STORE_DIR = "${config.xdg.dataHome}/password-store";
      PASSWORD_STORE_KEY = primaryKeyId;
    };
  };
  services.pass-secret-service.enable = true;

  # `pass init`の代わりに宣言的に`.gpg-id`を配置してストアを初期化します。
  # `pass-secret-service`が内部で使うプログラムは`PASSWORD_STORE_KEY`を読まず、
  # 起動時に`.gpg-id`の存在を必須とするため実ファイルの配置が避けられません。
  home.file."${storeRel}/.gpg-id".text = "${PASSWORD_STORE_KEY}\n";

  # `programs.password-store`による変数設定は、
  # GUIアプリやsystemdサービス(`emacs.service`など)には届かず、
  # magit経由のpushなどが失敗します。
  # ここで設定すればsystemdユーザマネージャ配下の全プロセスに伝播します。
  systemd.user.sessionVariables = {
    inherit
      PASSWORD_STORE_DIR
      PASSWORD_STORE_KEY
      ;
  };
}
