# 秘密鍵をgpg-vaultユーザへ隔離するagent(`module.nix`)を、
# 実際のユニットをその隔離のまま動かして確認します。
# ソケットの権限やGNUPGHOMEの権限が緩んでも、評価とブートは通ったまま退行します。
# 逆にユニットの隔離を絞りすぎてagentが鍵を扱えなくなっても、起動だけは成功します。
{
  lib,
  localLib,
  testers,
}:
let
  # vault側のpubringへ取り込ませる公開鍵のユーザID。
  importedUserId = "imported@example.com";
  # グループに入れるユーザと、入れないユーザ。
  member = "alice";
  outsider = "bob";
  # `/run/user/<uid>`を指すので、グループに入れるユーザのUIDを決めておきます。
  memberUid = 1000;
  # `clientUnits`に入れる、agentへ接続するユニット。
  clientService = "vault-client";
in
testers.runNixOSTest {
  name = "gpg-vault";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { pkgs, config, ... }:
    {
      imports = [ ./module.nix ];
      services.gpg-vault = {
        enable = true;
        # 鍵はテストの中で作るので、
        # フィンガープリントとkeygripは評価の時に分からず、ダミーを渡します。
        fingerprint = "0000000000000000000000000000000000000000";
        sshKeygrips = [ "0000000000000000000000000000000000000000" ];
        # 公開鍵のファイルだけは、取り込みが実際に通るように、ビルドの時に作った鍵のものを渡します。
        # 秘密鍵は捨てて、公開鍵だけを取り出します。
        publicKeyFile =
          pkgs.runCommand "gpg-vault-test-public-key.asc" { nativeBuildInputs = [ pkgs.gnupg ]; }
            ''
              export GNUPGHOME=$(mktemp -d)
              gpg --batch --pinentry-mode loopback --passphrase "" \
                --quick-generate-key ${importedUserId} ed25519 sign never
              gpg --batch --export --armor ${importedUserId} > $out
              gpgconf --kill gpg-agent
            '';
        users = [ member ];
        clientUnits = [ "${clientService}.service" ];
      };
      # agentへ接続するユニットの代わり。
      # sops-install-secretsと同じく、rootがvaultのGNUPGHOMEを指してagentへ繋ぎます。
      # ブートでは起動せず、テストが手で起動します。
      systemd.services.${clientService}.serviceConfig = {
        Type = "oneshot";
        Environment = [ "GNUPGHOME=${config.services.gpg-vault.gnupgHome}" ];
        ExecStart = pkgs.writeShellScript "vault-client" ''
          ${lib.getExe' pkgs.gnupg "gpg-connect-agent"} --no-autostart "getinfo version" /bye \
            | ${lib.getExe pkgs.gnugrep} --quiet "^D "
        '';
      };
      users.users = {
        ${member} = {
          isNormalUser = true;
          uid = memberUid;
          # モジュールが`users`のユーザに求めます。
          linger = true;
        };
        ${outsider}.isNormalUser = true;
      };
      environment.systemPackages = [
        pkgs.gnupg
        # SSHのソケットへ`ssh-add`で繋ぎます。
        pkgs.openssh
      ];
    };

  testScript =
    { containers, ... }:
    let
      inherit (containers) machine;
      inherit (machine.services.gpg-vault) gnupgHome;
      inherit (machine.nixpkgs.pkgs.gpg-vault)
        agentSocketName
        clientSocketLinks
        extraSocketName
        publicSocketNames
        socketDir
        sshSocketName
        ;
      sshSocket = "${socketDir}/${sshSocketName}";

      # gpgが全体の設定として読む`/etc/gnupg/gpg.conf`。
      gpgConfLines = lib.splitString "\n" machine.environment.etc."gnupg/gpg.conf".text;
      # グループに入ったユーザにだけ効く節。
      # グループに入れたのは1人なので、先頭の`[user]`の行より後が全てその節です。
      memberGpgConf = lib.tail gpgConfLines;
      # ユーザのsystemdが起動の時に読む`environment.d`に出すファイル。
      environmentConfLines =
        lib.splitString "\n"
          machine.environment.etc."environment.d/60-gpg-vault.conf".text;
      # `SSH_AUTH_SOCK`が指す、標準の場所のリンク。
      clientSshSocket = "$XDG_RUNTIME_DIR/gnupg/${sshSocketName}";
    in
    # 最初の`[user]`より前の行は全てのユーザに効くので、そこには何も置きません。
    assert lib.assertMsg (
      lib.head gpgConfLines == "[user ${member}]"
    ) "`/etc/gnupg/gpg.conf`が`[user ${member}]`で始まっていません";
    # 鍵を持たないagentを自分で起動しないようにする設定です。
    assert lib.assertMsg (lib.elem "no-autostart" memberGpgConf)
      "`/etc/gnupg/gpg.conf`の`[user ${member}]`に`no-autostart`の行がありません";
    # 制限付きのソケットで必ず出る警告を止める設定です。
    assert lib.assertMsg (lib.elem "quiet" memberGpgConf)
      "`/etc/gnupg/gpg.conf`の`[user ${member}]`に`quiet`の行がありません";
    assert lib.assertMsg (lib.elem "SSH_AUTH_SOCK=${clientSshSocket}" environmentConfLines)
      "`environment.d`に`SSH_AUTH_SOCK=${clientSshSocket}`の行がありません";
    # `SSH_AUTH_SOCK`が指す名前のリンクを、モジュールがSSHのソケットへ向けていること。
    assert lib.assertMsg (
      clientSocketLinks.${sshSocketName} or null == sshSocketName
    ) "`${sshSocketName}`のリンクがSSHのソケットへ向いていません";
    # テストはユニットのソケットとコマンドだけを取り出して動かすので、
    # ユーザマネージャがソケットを起動の時に待ち受けることは、ここで確かめます。
    assert lib.assertMsg (lib.elem "sockets.target" machine.systemd.user.sockets.dirmngr.wantedBy)
      "ユーザの`dirmngr.socket`が`sockets.target`から起動されません";
    localLib.nixosTestScript.fromFile ./nixos-test.py {
      symbols = [
        "machine"
        "subtest"
      ];
      args = {
        socket_dir = socketDir;
        public_socket_names = publicSocketNames;
        client_socket_links = clientSocketLinks;
        agent_socket_name = agentSocketName;
        extra_socket_name = extraSocketName;
        ssh_socket = sshSocket;
        vault_home = gnupgHome;
        imported_user_id = importedUserId;
        inherit member outsider;
        member_uid = memberUid;
        # NixOSはユーザごとのtmpfilesの規則を、ユーザごとのプロファイルの下に置きます。
        member_xdg_config_dir = "/etc/profiles/per-user/${member}/etc/xdg";
        client_unit = "${clientService}.service";
        # ユーザのユニットの`%t`は、そのユーザの`XDG_RUNTIME_DIR`に展開されます。
        dirmngr_socket =
          lib.replaceStrings [ "%t" ] [ "/run/user/${toString memberUid}" ]
            machine.systemd.user.sockets.dirmngr.socketConfig.ListenStream;
        dirmngr_command = machine.systemd.user.services.dirmngr.serviceConfig.ExecStart;
      };
    };
}
