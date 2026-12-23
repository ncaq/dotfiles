{ pkgs, ... }:
let
  releaseAgeDays = 3;
in
{
  home.packages = with pkgs; [
    cargo-outdated
    cargo-watch
    # 外部のOSSがrustupを前提にしているので入れます。
    rustup
  ];

  programs.cargo = {
    enable = true;
    # cargoはrustupが管理するツールチェインのものを使うので、
    # このモジュールではパッケージを入れずに`~/.cargo/config.toml`の生成だけを任せます。
    package = null;
    # Cargo 1.100以降で使えます。
    # `registries.<name>.min-publish-age`で上書きしない限り全てのレジストリに効きます。
    # 既に`Cargo.lock`にあるバージョンは対象外で、
    # `cargo install`にも効きません。
    # [Configuration - The Cargo Book](https://doc.rust-lang.org/cargo/reference/config.html#registryglobal-min-publish-age)
    # [Stabilize minimum publish age configurations by weihanglo · Pull Request #17335 · rust-lang/cargo](https://github.com/rust-lang/cargo/pull/17335)
    settings.registry.global-min-publish-age = "${toString releaseAgeDays} days";
  };
}
