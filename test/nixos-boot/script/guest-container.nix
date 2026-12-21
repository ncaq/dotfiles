# 構成をホストの外に持つコンテナ(`nixos/container/template.nix`)が、
# テストVMの中で実際に起動して使えることを確認します。
# 今はseminarのynspise(`nixos/host/seminar/ynspise.nix`)だけです。
#
# このコンテナは独立したホストの構成をそのまま起動するので、
# 他のコンテナと違って、ホストの構成を評価してもコンテナの中の振る舞いは確かめられません。
# ホスト自身のブートテストもVMとしてはブートできないので持っていません。
# 実際に`pick`のユーザ名前空間の中で起動して、以下を見ます。
#
# - プロファイルが無い状態から、最初の世代が置かれてコンテナが起動すること
# - 残すディレクトリが、中のユーザの所有に見えること。
#   idmapか所有者の数値のIDが崩れると、評価は通ったまま中から書けなくなります
# - 中のユーザが`sudo`でrootになれること。
#   ホスト側のユニットに`NoNewPrivileges`が残ると、評価は通ったまま中で権限が上がらなくなります
# - sshdが待ち受けていて、ホスト鍵が残すディレクトリに作られること
# - tailscaledが起動していること。
#   tailnetには繋がりませんが、
#   ユニットのハードニングとTUNのデバイスがコンテナの中で成り立つことは見られます
#
# 中のコマンドは、ホストから`systemd-run --machine`で中のsystemdに頼んで動かします。
{
  lib,
  config,
  ...
}:
let
  guests = lib.filterAttrs (_: c: c.flake != null) config.containers;
  # 中の通常のユーザ。全てのホストで同じ名前なので、ホストの構成から引きます。
  user = lib.findFirst (name: config.users.users.${name}.isNormalUser) null (
    lib.attrNames config.users.users
  );
in
if guests == { } then
  null
else
  {
    names = lib.attrNames guests;
    inherit user;
  }
