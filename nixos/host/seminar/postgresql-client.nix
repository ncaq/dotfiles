/**
  `postgresql.nix`のPostgreSQLへpeer認証で繋ぐコンテナの定型を、
  `containers.<name>.local.postgres`の宣言から生成する。

  コンテナと同じ名前のユーザが、同じ名前のデータベースへUnixソケットで繋ぐ。
  そのために以下を揃える。

  - `postgresClient`へ登録して、データベースとユーザと、自分専用の中継のソケットを用意させる
  - 中継のソケットのある`/run/postgresql-client/<name>`を、
    コンテナの中の`/run/postgresql`へ読み取り専用で渡す。
    クライアントの接続先は`/run/postgresql`のままでよい
  - DBが接続を受け付けてからコンテナを起動する。
    構成の切り替えで再起動しないコンテナは除く

  中継を挟む理由は`postgresql.nix`に書いている。

  ソケットの所有者はPostgreSQLのコンテナの中の同じ名前のユーザで、
  idmapでコンテナの中のこのユーザに見える。
  IDを揃える必要があるのでDynamicUserにはできず、
  `local.serviceUser`も有効にしてIDを固定したユーザを作る。
  ソケットは同じ名前のグループにも開いているので、
  コンテナの中の他のユーザも、そのグループに入れれば繋がる。
*/
{ lib, config, ... }:
let
  clients = lib.attrNames (lib.filterAttrs (_: c: c.local.postgres) config.containers);
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options.local.postgres = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "`postgresql.nix`のPostgreSQLへ、コンテナと同じ名前のユーザでpeer認証で繋ぐか。";
          };

          config = lib.mkIf config.local.postgres {
            local = {
              serviceUser = true;
              idmapBindMounts."/run/postgresql".hostPath = "/run/postgresql-client/${name}";
            };
          };
        }
      )
    );
  };

  config = {
    postgresClient = clients;

    # 構成の切り替えで再起動しないコンテナには依存を付けない。
    # `requires`の相手が再起動すると一緒に再起動されるので、
    # PostgreSQLのコンテナが変わるたびに、止めないはずの中の作業が殺される。
    # ソケットはディレクトリごと渡しているので、PostgreSQLが後から起動しても再起動しても繋がる。
    systemd.services = lib.listToAttrs (
      map (
        name:
        lib.nameValuePair "container@${name}" {
          requires = [ "postgresql-ready.service" ];
          after = [ "postgresql-ready.service" ];
        }
      ) (lib.filter (name: config.containers.${name}.restartIfChanged) clients)
    );
  };
}
