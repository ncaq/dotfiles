{
  pkgs,
  config,
  lib,
  hardening,
  ...
}:
let
  # PostgreSQLのバージョンによってdataDirなどが変更される。
  # `stateVersion`依存でデフォルトバージョンは定まりますが、
  # 明示的に指定して意図しないアップグレードを防ぎます。
  postgresql = pkgs.postgresql_18;
  # コンテナのモジュールでは`config`がコンテナ自身のものになるため、
  # ホスト側のオプションはここで束縛しておく。
  inherit (config) serviceUser;
  postgresUser = serviceUser.postgres;
  clientNames = config.postgresClient;
  clientExtensions = config.postgresExtension;
  clientLimits = config.postgresLimit;
  # `CREATE EXTENSION`に使う拡張名と`postgresql.pkgs`の属性名は一致しないため、
  # 対応表で変換する。
  extensionPackageNames = {
    vector = "pgvector";
  };
  extensionNames = lib.unique (lib.concatLists (lib.attrValues clientExtensions));
  # クライアントごとの中継のソケットを置くホスト側のディレクトリ。
  # PostgreSQLのコンテナとそのクライアントにだけ渡す。
  clientDir = name: "/run/postgresql-client/${name}";
  # 接続の受け付けを確かめる`postgresql-ready.service`が使うクライアント。
  # `pg_isready`は認証を終えずに応答だけを見るので、どのクライアントのソケットでも足りる。
  # ホストで動くクライアントの`healthcheck`(`healthcheck.nix`)を借りる。
  readyClient = "healthcheck";
in
{
  options = {
    postgresClient = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        PostgreSQLへpeer認証で接続するクライアントユーザ名のリスト。
        クライアントは`/run/postgresql-client/<name>`のソケットへ繋ぐ。
        コンテナは`containers.<name>.local.postgres`(`postgresql-client.nix`)で登録するので、
        直接書くのはホストで動くクライアントだけ。
      '';
    };
    postgresExtension = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      description = "データベース名から、そのデータベースでCREATE EXTENSIONする拡張名リストへのマップ";
    };
    postgresLimit = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            connection = lib.mkOption {
              type = lib.types.ints.positive;
              description = "同時に繋げる数の上限。";
            };
            setting = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              description = "`ALTER ROLE ... SET`で、そのクライアントのセッションの既定値にする設定。";
            };
          };
        }
      );
      default = { };
      description = ''
        クライアントユーザ名から、他のクライアントを巻き込まないための上限へのマップ。
        書かないクライアントには上限を付けない。
      '';
    };
  };

  config = {
    containers.postgresql = {
      # nixpkgsのデフォルトは1分ですが、
      # ホストの負荷が高いとコンテナ内のsystemdがreadyを通知するまでに1分を超える事があります。
      # CIのブートテストの初回起動でも超えます。
      # 起動が遅いだけでコンテナを殺されないように余裕を持たせます。
      timeoutStartSec = "5min";
      # `machineAddresses`へ意図的に載せず、IPアドレスを持たない状態にしている。
      # `privateNetwork`でホストのネットワークスタックから隔離されているので、
      # TCPでは誰も繋げない。
      #
      # クライアントはPostgreSQLのソケットへ直接は繋がず、
      # クライアントごとのソケットから、このコンテナの中の中継を通して繋ぐ。
      #
      # peer認証は、`SO_PEERCRED`で得た相手のUIDをこのコンテナのユーザ名前空間で解決して照合する。
      # カーネルはUIDを読む側のユーザ名前空間の値に変換して、
      # 範囲の外のUIDは65534(nobody)にする。
      # このコンテナもクライアントも`pick`で別々の範囲に割り当てられるので、
      # 直接繋ぐと誰もユーザ名に解決できない。
      # 中継はこのコンテナの中でクライアントと同じ名前のユーザとして動くので、
      # PostgreSQLからはそのユーザが繋いできたように見える。
      #
      # クライアントごとのソケットはそのクライアントにしか渡さないので、
      # コンテナの中で他のユーザになっても、自分のソケットの中継のユーザとしてしか繋げない。
      # 全てのクライアントへ同じソケットを渡してUIDで見分けると、
      # コンテナのrootを取ったものが他のクライアントのUIDになりすませる。
      #
      # ソケットの所有者はこのコンテナの中のクライアントのユーザで、
      # クライアントのコンテナにもidmapで同じIDのまま見える。
      # そのためクライアントのユーザのIDはこのコンテナとクライアントで揃える。
      local.idmapBindMounts = {
        "/var/lib/postgresql" = {
          hostPath = "/var/lib/postgresql";
          isReadOnly = false;
        };
      }
      // lib.genAttrs (map clientDir clientNames) (path: {
        hostPath = path;
        isReadOnly = false;
      });
      config =
        { lib, config, ... }:
        {
          # データベースがホスト側で`ja_JP.UTF-8`で初期化されているため、
          # コンテナ内でも同じロケールが必要。
          i18n.defaultLocale = "ja_JP.UTF-8";
          # postgresユーザは、idmapで渡すデータディレクトリの所有者とIDを揃えます。
          # クライアントのユーザは中継を動かすユーザで、
          # ソケットの所有者としてクライアントの側とIDを揃えます。
          users = {
            users = {
              postgres = {
                inherit (postgresUser) uid;
                group = "postgres";
                isSystemUser = true;
              };
            }
            // lib.listToAttrs (
              map (name: {
                inherit name;
                value = {
                  inherit (serviceUser.${name}) uid;
                  group = name;
                  isSystemUser = true;
                };
              }) clientNames
            );
            groups = {
              postgres.gid = postgresUser.gid;
            }
            // lib.listToAttrs (
              map (name: {
                inherit name;
                value.gid = serviceUser.${name}.gid;
              }) clientNames
            );
          };
          services.postgresql = {
            enable = true;
            package = postgresql;
            # JITコンパイラは単純なクエリには使われずデメリットが薄いため、
            # 有効にしておくメリットの方が大きいと判断して雑に有効化しておきます。
            # `package`に`postgresql_18_jit`を渡すだけでは、
            # モジュールがJIT無しのパッケージへ差し替えるので有効になりません。
            enableJIT = true;
            # sameuser: データベース名とユーザ名が一致する場合のみ接続を許可する。
            # 各クライアントが他のクライアントのデータベースに接続することを防ぐ。
            authentication = lib.mkForce ''
              local sameuser all peer
              local all postgres peer
            '';
            # 書かないとコンテナのタイムゾーンがセッションの既定値になる。
            # `timestamp without time zone`の列へ`now()`を入れるクライアントがいると、
            # コンテナのタイムゾーンを変えた時に、それまでの行と新しい行で基準がずれる。
            # 既にあるデータはUTCで入っているので、UTCに固定する。
            settings.timezone = "UTC";
            ensureDatabases = clientNames;
            ensureUsers = map (name: {
              inherit name;
              ensureDBOwnership = true;
              # 宣言を消した時に前の上限が残らないように、無制限を表す`-1`も明示する。
              ensureClauses.connection_limit = clientLimits.${name}.connection or (-1);
            }) clientNames;
            extensions = ps: map (ext: ps.${extensionPackageNames.${ext}}) extensionNames;
          };
          systemd = {
            # クライアントごとの中継。
            # ソケットはsystemdが先に用意するので、
            # PostgreSQLの起動を待つ間に来た接続は失敗せずに待たされる。
            # 所有者とモードで、クライアントの中でもそのユーザとグループだけに繋がせる。
            sockets = lib.listToAttrs (
              map (
                name:
                lib.nameValuePair "postgresql-proxy-${name}" {
                  description = "PostgreSQL socket for ${name}";
                  wantedBy = [ "sockets.target" ];
                  listenStreams = [ "${clientDir name}/.s.PGSQL.5432" ];
                  socketConfig = {
                    SocketUser = name;
                    SocketGroup = name;
                    SocketMode = "0660";
                  };
                }
              ) clientNames
            );
            services = {
              # ensure系に仕組みがまだ無いものは、
              # ensure系と同じsetupサービスへ追記してsuperuserで設定する。
              postgresql-setup.script = lib.mkAfter (
                # trustedではない拡張はデータベースの所有者では作成できない。
                lib.concatStrings (
                  lib.mapAttrsToList (
                    db:
                    lib.concatMapStrings (ext: ''
                      psql -d '${db}' -tAc 'CREATE EXTENSION IF NOT EXISTS "${ext}"'
                    '')
                  ) clientExtensions
                )
                # 宣言から消した設定が残らないように、全て消してから入れ直す。
                # クライアントごと宣言から消した時のために、宣言の無いクライアントの設定も消す。
                # `-c`に並べた文は1つのトランザクションになるので、消えたままの瞬間は無い。
                + lib.concatMapStrings (
                  role:
                  let
                    statements = [
                      ''ALTER ROLE "${role}" RESET ALL''
                    ]
                    ++ lib.mapAttrsToList (key: value: "ALTER ROLE \"${role}\" SET ${key} = '${value}'") (
                      clientLimits.${role}.setting or { }
                    );
                  in
                  ''
                    psql -tAc ${lib.escapeShellArg (lib.concatStringsSep "; " statements)}
                  ''
                ) clientNames
              );
            }
            // lib.listToAttrs (
              map (
                name:
                lib.nameValuePair "postgresql-proxy-${name}" {
                  description = "PostgreSQL proxy for ${name}";
                  requires = [ "postgresql.service" ];
                  after = [ "postgresql.service" ];
                  # Unixソケットからコンテナの中のPostgreSQLのUnixソケットへ中継するだけ。
                  serviceConfig = hardening.unixSocket // {
                    User = name;
                    Group = name;
                    # systemd-socket-proxydは`bin/`ではなく`lib/systemd/`に配置されるため、
                    # `lib.getExe'`は使えない。
                    ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd /run/postgresql/.s.PGSQL.5432";
                  };
                }
              ) clientNames
            );
          };
        };
    };

    # ホスト側にもpostgresユーザを作成。
    # データディレクトリの所有権とtmpfilesルールに必要。
    users = {
      users.postgres = {
        inherit (postgresUser) uid;
        group = "postgres";
        isSystemUser = true;
        home = "/var/lib/postgresql";
      };
      groups.postgres.gid = postgresUser.gid;
    };

    systemd = {
      services = {
        # `postgresql-ready.service`はoneshotなので、
        # コンテナの初回起動が失敗して依存失敗で止まると、
        # コンテナがRestartで上がり直しても誰も起動し直さず、
        # これに依存するサービスが全て止まったままになります。
        # コンテナが動いている間は`postgresql-ready.service`を起動し続けるようにします。
        # `RemainAfterExit = true`なので成功後はactiveのままとなり、
        # 起動のループにはなりません。
        "container@postgresql".upholds = [ "postgresql-ready.service" ];

        # コンテナの起動とPostgreSQLの接続受付開始にはタイムラグがあるため、
        # `pg_isready`で実際に接続可能になるまで待機するサービスを用意する。
        # 依存サービスは`container@postgresql.service`ではなくこのサービスをafterに指定する。
        postgresql-ready = {
          requires = [ "container@postgresql.service" ];
          after = [ "container@postgresql.service" ];
          bindsTo = [ "container@postgresql.service" ];
          # PostgreSQLを使うコンテナが必要とするので、理由は`nixos/container/switch.nix`に書いています。
          stopIfChanged = false;
          # 中継のソケットが未生成の場合`pg_isready`は`--timeout`に関わらず即座に終了するため、
          # systemdのリスタートで1秒間隔でリトライさせます。
          #
          # ソケットがあれば、コンテナの中のsystemdが先に接続を受けて、
          # PostgreSQLが起動するまで中継の起動を待たせるので、1回の試行は`--timeout`まで掛かります。
          # そのため起動の上限の30回に届くのは、
          # ソケットが無いか中継が失敗して、即座に終わる試行が続いた時だけです。
          # PostgreSQLの起動が遅いだけなら、上限に届かずに待ち続けます。
          # 上限に届いて失敗しても、コンテナが動いている間は上の`upholds`が起動し直すので、
          # これは最終的な上限ではなく、即座に終わる試行を繰り返す間隔を抑えるものです。
          startLimitBurst = 30;
          startLimitIntervalSec = 60;
          # pg_isreadyはUNIXソケットに接続を試みるだけ。
          serviceConfig = hardening.unixSocket // {
            Type = "oneshot";
            RemainAfterExit = true;
            User = readyClient;
            Group = readyClient;
            ExecStart = "${postgresql}/bin/pg_isready -h ${clientDir readyClient} --timeout=5";
            Restart = "on-failure";
            RestartSec = "1s";
          };
        };
      };

      tmpfiles.rules = [
        "d /var/lib/postgresql 0750 postgres postgres -"
        "d /run/postgresql-client 0755 root root -"
      ]
      ++ map (name: "d ${clientDir name} 0750 ${name} ${name} -") clientNames;
    };

    # 名前の参照先が定義済みであることを検査。
    assertions =
      let
        serviceUserNames = lib.attrNames config.serviceUser;
        unknownClient = lib.filter (name: !(lib.elem name serviceUserNames)) clientNames;
        unknownExtensionDb = lib.filter (db: !(lib.elem db clientNames)) (lib.attrNames clientExtensions);
        unknownLimit = lib.filter (name: !(lib.elem name clientNames)) (lib.attrNames clientLimits);
        unknownExtension = lib.filter (ext: !(extensionPackageNames ? ${ext})) extensionNames;
      in
      [
        {
          assertion = unknownClient == [ ];
          message =
            "postgresClient contains names not defined in serviceUser: "
            + lib.concatStringsSep ", " unknownClient;
        }
        {
          assertion = unknownExtensionDb == [ ];
          message =
            "postgresExtension contains databases not defined in postgresClient: "
            + lib.concatStringsSep ", " unknownExtensionDb;
        }
        {
          assertion = unknownLimit == [ ];
          message =
            "postgresLimit contains names not defined in postgresClient: "
            + lib.concatStringsSep ", " unknownLimit;
        }
        {
          assertion = unknownExtension == [ ];
          message =
            "postgresExtension contains extensions not defined in extensionPackageNames: "
            + lib.concatStringsSep ", " unknownExtension;
        }
        {
          assertion = lib.elem readyClient clientNames;
          message = "postgresql-ready uses the socket of ${readyClient}, which is not in postgresClient";
        }
      ];
  };
}
