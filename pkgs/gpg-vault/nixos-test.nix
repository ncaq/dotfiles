# 秘密鍵をgpg-vaultユーザへ隔離するagent(`module.nix`)を確認します。
# ソケットの権限やGNUPGHOMEの権限が緩んでも、評価とブートは通ったまま退行します。
# 逆にユニットの隔離を絞りすぎてagentが鍵を扱えなくなっても、起動だけは成功します。
#
# systemd-nspawnのコンテナの中で`module.nix`の実際のユニットを、その隔離のまま動かして確かめます。
# ホストの構成には依らないので、ホストをブートするテストではなくここに置いています。
# 実行するnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いてあります。
#
# 鍵はテストの中で作ります。
# フィンガープリントとkeygripは評価の時に分からないので、モジュールへはダミーを渡します。
# 公開鍵のファイルだけは、取り込みが実際に通るように、ビルドの時に作った鍵のものを渡します。
#
# 以下を見ます。
#
# - agentが起動して、公開鍵がvault側のpubringへ取り込まれること
# - 公開するソケットがgpg-vaultグループにだけ開いていて、全てのコマンドを受け付けるソケットは閉じていること
# - gpg-vaultユーザが、全てのコマンドを受け付けるソケット経由で鍵を作れること
# - グループに入ったユーザのtmpfilesの規則が、標準のソケットの場所にagentへのリンクを置くこと
# - グループに入ったユーザが、制限付きのソケット経由で署名と復号をできること
# - そのユーザからは、秘密鍵のエクスポートとインポートと鍵の生成がagentに拒否されること
# - 鍵の削除とパスフレーズの変更も拒否されて、秘密鍵がvaultに残ること
# - そのユーザからもvaultのGNUPGHOMEは読めず、自分の側に秘密鍵のファイルが無いこと
# - グループに入っていないユーザは、ソケットへ繋げないこと
# - SSHのソケットも、グループのユーザにだけ応答すること
# - agentを再起動しても、ソケットが同じ場所に同じ権限でできること
# - `clientUnits`に入れたユニットを起動すると、agentが引き込まれて先に起動すること
#
# グループに入ったユーザのgpgは、モジュールが置いたリンクと全体の`gpg.conf`だけでagentへ繋ぎます。
# テストはそのユーザの`~/.gnupg`に設定を置かないので、
# リンクの先がパッケージの`socketDir`からずれたり、全体の設定がそのユーザに効かなくなったりすると、
# 署名が通らなくなるか、警告が出ます。
# `gpg.conf`と`environment.d`に出す設定の行は、マシンを動かす前に、その構成を評価した結果で見ます。
#
# コンテナの中ではPAMの補助プログラムが無く、ユーザマネージャ(`user@<uid>.service`)が起動しません。
# ユーザマネージャが起動の時に行うユーザのtmpfilesの適用だけは、テストが代わりに行います。
#
# グループに入っていないユーザには、モジュールはリンクを置きません。
# リンクをテストが手で置いて、権限で拒否されることを見ます。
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

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { pkgs, config, ... }:
    {
      imports = [ ./module.nix ];
      services.gpg-vault = {
        enable = true;
        fingerprint = "0000000000000000000000000000000000000000";
        sshKeygrips = [ "0000000000000000000000000000000000000000" ];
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
      # 場所と名前はここに直に書かず、モジュールとパッケージの値から引きます。
      # 直に書くと、モジュールの側で場所を変えた時に、テストだけが古い場所を見続けます。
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
      };
    };
}
