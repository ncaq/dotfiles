/**
  seminarのPostgreSQLにある、ynspise専用のデータベースを使うための設定。

  seminarの他のコンテナと同じ仕組みで、
  `/run/postgresql`のソケットから、`ynspise`のロールで`ynspise`のデータベースへ繋がる。
  ソケットを渡すのは`nixos/host/seminar/postgresql-client.nix`。
*/
{
  pkgs,
  lib,
  config,
  username,
  ...
}:
let
  name = "ynspise";
  postgresql = config.local.postgresql.package;
  # libpqは何も指定しないと、OSのユーザ名をロールとデータベースの名前に使う。
  # `psql`だけで繋がるように、ロールの既定をこのコンテナのものにする。
  # データベースの既定はロールと同じ名前になる。
  #
  # ロールを`username`と同じ名前にすれば要らないが、その名前は他の用途のために空けておく。
  #
  # `PGUSER`を環境全体に置くと、libpqを使う全てのプログラムに効いて、
  # 既定のユーザ名で一時的なPostgreSQLを立てるテストが、存在しないロールで繋ごうとして失敗する。
  # `PGHOST`がある時は別のサーバへ繋ごうとしているので、ここでも既定を変えない。
  psql = pkgs.writeShellApplication {
    name = "psql";
    text = ''
      if [[ -z "''${PGHOST:-}" ]]; then
        export PGUSER="''${PGUSER:-${name}}"
      fi
      exec ${lib.getExe' postgresql "psql"} "$@"
    '';
  };
in
{
  # `pg_dump`は自分より新しいメジャーバージョンのサーバを拒むので、
  # サーバ(`nixos/host/seminar/postgresql.nix`)とメジャーバージョンを揃える。
  # 食い違っていないかは`nixos/host/seminar/ynspise.nix`が確かめる。
  options.local.postgresql.package = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    default = pkgs.postgresql_18;
    defaultText = lib.literalExpression "pkgs.postgresql_18";
    description = "`psql`や`pg_dump`などのコマンドを入れるPostgreSQLのパッケージ。";
  };

  config = {
    users = {
      # ソケットの所有者。
      # IDは`nixos/host/seminar/machine-mapping.nix`の`serviceUser`と同じ値で、
      # 食い違っていないかは`nixos/container/template.nix`が確かめる。
      users.${name} = {
        uid = 503;
        group = name;
        isSystemUser = true;
      };
      groups.${name}.gid = 503;
      # ソケットはグループにも開いているので、`sudo`を通さずに繋がる。
      users.${username}.extraGroups = [ name ];
    };

    environment = {
      systemPackages = [
        postgresql
        (lib.hiPrio psql)
      ];
      # 一緒に入る`initdb`は、呼ばれたパスから見た`share/postgresql`のテンプレートを読む。
      # 既定ではリンクされず、壊れたインストールだと言って失敗するので、
      # nixpkgsのPostgreSQLのモジュールと同じくリンクさせる。
      pathsToLink = [ "/share/postgresql" ];
    };
  };
}
