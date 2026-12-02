{ pkgs, ... }:
let
  releaseAgeDays = 3;
in
{
  home.packages = with pkgs; [
    cargo-outdated
    cargo-watch
    rustup
  ];

  # サプライチェーン攻撃のリスク低減として、
  # Cargoの依存関係の解決でリリース後3日経過したバージョンだけを選ぶように設定します。
  # 悪意あるパッケージがpublishされてから検出・取り下げされるまでの猶予を確保する目的です。
  #
  # cargoはrustupが管理するツールチェインのものを使うので、
  # このモジュールではパッケージを入れずに`~/.cargo/config.toml`の生成だけを任せます。
  programs.cargo = {
    enable = true;
    package = null;
    # `registry.global-min-publish-age`(単位付きの期間の文字列)。
    # Cargo 1.100で安定化されました。
    # `registries.<name>.min-publish-age`で上書きしない限り全てのレジストリに効きます。
    # 既に`Cargo.lock`にあるバージョンは対象外で、
    # `cargo install`にも効きません。
    # [Configuration - The Cargo Book](https://doc.rust-lang.org/cargo/reference/config.html#registryglobal-min-publish-age)
    # [Stabilize minimum publish age configurations by weihanglo · Pull Request #17335 · rust-lang/cargo](https://github.com/rust-lang/cargo/pull/17335)
    settings.registry.global-min-publish-age = "${toString releaseAgeDays} days";
  };
}
