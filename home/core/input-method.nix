{
  lib,
  pkgs,
  isClient,
  isWSL,
  ...
}:
let
  # protobufのテキスト形式の文字列リテラルにする。
  # テーブルはタブ区切りの行の集まりなので、
  # リテラルを壊す文字と改行とタブだけをエスケープすれば済む。
  # UTF-8のバイト列はそのまま書ける。
  toTextprotoString =
    text: "\"" + lib.replaceStrings [ "\\" "\"" "\n" "\t" ] [ "\\\\" "\\\"" "\\n" "\\t" ] text + "\"";
  # Mozcの設定`config1.db`は`mozc.config.Config`のprotobufのバイナリ。
  # テーブル以外の設定は`mozc/config.textproto`に書き、
  # キーマップとローマ字テーブルは単体でも配布している`mozc/keymap.txt`と`mozc/nlod.txt`を唯一の出所にして、
  # ここで1つのテキスト形式にまとめる。
  mozcConfigTextproto = pkgs.writeText "mozc-config.textproto" ''
    ${builtins.readFile ../../mozc/config.textproto}
    custom_keymap_table: ${toTextprotoString (builtins.readFile ../../mozc/keymap.txt)}
    custom_roman_table: ${toTextprotoString (builtins.readFile ../../mozc/nlod.txt)}
  '';
  # スキーマは実際に動かす変換サーバと同じソースのものを使う。
  mozcConfig =
    pkgs.runCommand "mozc-config1.db"
      {
        nativeBuildInputs = [ pkgs.protobuf ];
        protoPath = "${pkgs.mozc-ut.src}/src";
      }
      ''
        protoc \
          --encode=mozc.config.Config \
          --proto_path="$protoPath" \
          "$protoPath/protocol/config.proto" \
          < ${mozcConfigTextproto} > "$out"
      '';
in
# EmacsのGUIで日本語を入力する環境だけで入れます。
# クライアントPCではfcitx5(`home/client/fcitx5.nix`)と並べて使い、
# WSLではWSLgのEmacsでこれだけを使います。
lib.mkIf (isClient || isWSL) {
  home.packages = with pkgs; [
    # Emacsのmozc.elが変換サーバと話すための`mozc_emacs_helper`。
    # ヘルパは変換サーバのパスをビルド時に埋め込んでいて、
    # 動いているサーバの実行ファイルがそのパスと違うと繋がない。
    # fcitx5-mozc-utが起動するのと同じUT辞書入りのサーバを指すようにビルドする。
    (emacs-mozc.override { mozc = mozc-ut; })
  ];

  # 変換サーバは設定画面で設定を変えるたびに、
  # 一時ファイルをrenameしてこのリンクを実ファイルへ置き換えるので、
  # 強制的に上書きする。
  # 設定画面で変えた内容は次の適用で消えるため、
  # 残したい設定は`mozc/config.textproto`へ書き戻す。
  # 変換サーバは起動時にしかこのファイルを読まないので、
  # 反映には`mozc_server`の再起動が要る。
  xdg.configFile."mozc/config1.db" = {
    force = true;
    source = mozcConfig;
  };
}
