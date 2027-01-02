# 実機のPostgreSQLのコンテナの中で、クライアントが自分専用の中継のソケットから自分のユーザとして繋がることと、
# `postgresExtension`で宣言した拡張が実際に作られることと、
# `postgresLimit`で宣言した上限が効くことと、JITコンパイラが動くことを確認します。
# 中継の仕組みは`postgresql.nix`に書いています。
#
# 中継のユーザを取り違えると、評価は通ったまま、繋がらなくなるか、他のユーザとして繋がってしまいます。
# `CREATE EXTENSION`は`postgresql-setup`へ`lib.mkAfter`で継ぎ足したスクリプトが実行するので、
# 構文やpsqlの呼び出しの誤りは、動かすまで分かりません。
#
# クライアントとは別のユーザ名前空間にいても、ソケットの所有者がidmapで揃うことは、
# コンテナの外枠が決めるので、ブートテストの`postgresql`が見ます。
{
  lib,
  testers,
  localLib,
  seminar,
}:
let
  inherit (seminar.config)
    containers
    postgresClient
    postgresExtension
    postgresLimit
    serviceUser
    ;
  # 接続するユーザから、そのIDへの対応です。
  owners = lib.genAttrs ([ "postgres" ] ++ postgresClient) (user: {
    inherit (serviceUser.${user}) uid gid;
  });
  # クライアントから、そのソケットのあるディレクトリへの対応です。
  socketDirs = lib.genAttrs postgresClient (
    client:
    dirOf (
      lib.head containers.postgresql.config.systemd.sockets."postgresql-proxy-${client}".listenStreams
    )
  );
in
assert lib.assertMsg (lib.length postgresClient >= 2) "他のクライアントのソケットを試すのに、クライアントが2つ以上要ります";
assert lib.assertMsg (postgresExtension != { }) "確かめる拡張がありません";
assert lib.assertMsg (postgresLimit != { }) "確かめる上限がありません";
testers.runNixOSTest {
  name = "seminar-postgresql";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにします。
  node.pkgsReadOnly = false;

  containers.machine.imports = localLib.containerDefinitions seminar "postgresql";

  testScript = localLib.nixosTestScript.fromFile ./postgresql.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = {
      inherit owners;
      socket_dirs = socketDirs;
      server_socket_dir = "/run/postgresql";
      extensions = postgresExtension;
      limits = postgresLimit;
    };
  };
}
