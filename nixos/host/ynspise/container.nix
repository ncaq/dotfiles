/**
  NixOS Containerのゲストとして動くための設定。

  カーネルやブートローダを持たないことなどは、
  nixpkgsの`container-config.nix`が`boot.isNspawnContainer`を見て揃える。
  ここにはそれで足りないものを書く。

  コンテナの外枠は`nixos/host/seminar/ynspise.nix`にある。
  `nixos/container/template.nix`が他のコンテナの中へ入れている既定値は、
  構成をホストの外に持つこのコンテナには入らないので、
  このディレクトリの構成が自分で持つ。
*/
{
  boot.isNspawnContainer = true;

  # 鍵は持たせない。
  # 既定ではホスト名がholderの名前になり、`key/holders.json`に載っていないと警告が出る。
  # 鍵を持たないので、sops-nixのシークレットも宣言されない(`nixos/core/sops.nix`)。
  local.keyHolder.name = null;

  # ストアはseminarのnix-daemonを通して使う。
  # nixpkgsは環境変数の`NIX_REMOTE`で伝えるが、
  # `sudo`は環境変数を引き継がないので、`sudo nixos-rebuild`には届かない。
  # コンテナの中のrootは`/nix/var/nix`へ書けるので、
  # 届かないとNixはストアを直接開こうとして、読み取り専用のデータベースで失敗する。
  # 設定に書けば呼び出し方に依らずに効く。
  nix.settings.store = "daemon";
}
