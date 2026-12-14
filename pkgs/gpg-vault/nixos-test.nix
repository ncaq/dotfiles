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
# - グループに入ったユーザが、制限付きのソケット経由で署名と復号をできること
# - そのユーザからは、秘密鍵のエクスポートとインポートと鍵の生成がagentに拒否されること
# - 鍵の削除とパスフレーズの変更も拒否されて、秘密鍵がvaultに残ること
# - そのユーザからもvaultのGNUPGHOMEは読めず、自分の側に秘密鍵のファイルが無いこと
# - グループに入っていないユーザは、ソケットへ繋げないこと
# - SSHのソケットも、グループのユーザにだけ応答すること
# - agentを再起動しても、ソケットが同じ場所に同じ権限でできること
# - `clientUnits`に入れたユニットを起動すると、agentが引き込まれて先に起動すること
#
# クライアント側の`home-module.nix`は、グループに入ったユーザの構成としてhome-managerで評価します。
# そこから出てきたユーザのtmpfilesの規則と`gpg.conf`を、そのユーザへそのまま適用します。
# そのユーザのgpgは、`home-module.nix`が決めたリンクと設定だけでagentへ繋ぐので、
# リンクの先がパッケージの`socketDir`からずれると、署名が通らなくなります。
# `gpg.conf`と`environment.d`に出す設定の行は、マシンを動かす前に、その構成を評価した結果で見ます。
#
# home-managerの有効化そのものは動かしません。
# 有効化はnix-daemonを必要としますが、コンテナの中のnix-daemonはストアの所有者を変えられずに失敗します。
# 生成されたファイルを置くところだけを、テストが代わりに行います。
#
# グループに入っていないユーザはhome-managerを使わず、リンクをテストが手で置きます。
{
  homeManagerConfiguration,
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

      # `home-module.nix`を有効にした、グループに入ったユーザのhome-managerの構成。
      home =
        (homeManagerConfiguration {
          inherit (machine.nixpkgs) pkgs;
          modules = [
            ./home-module.nix
            {
              home = {
                username = member;
                homeDirectory = machine.users.users.${member}.home;
                inherit (machine.system) stateVersion;
              };
              programs.gpg.enable = true;
              services.gpg-vault.enable = true;
            }
          ];
        }).config;
      # その構成から出てきたファイル。
      # `source`はストアの中のファイルで、テストのマシンからもそのまま読めます。
      gpgConf = home.home.file."${home.programs.gpg.homedir}/gpg.conf";
      userTmpfiles = home.xdg.configFile."user-tmpfiles.d/home-manager.conf";
      # ユーザのsystemdが起動の時に読む`environment.d`に出すファイル。
      environmentConf = home.xdg.configFile."environment.d/10-home-manager.conf";
      linesOf = file: lib.splitString "\n" file.text;
    in
    # 鍵を持たないagentを自分で起動しないようにする設定です。
    assert lib.assertMsg (lib.elem "no-autostart" (
      linesOf gpgConf
    )) "`home-module.nix`の`gpg.conf`に`no-autostart`の行がありません";
    # 制限付きのソケットで必ず出る警告を止める設定です。
    assert lib.assertMsg (lib.elem "quiet" (
      linesOf gpgConf
    )) "`home-module.nix`の`gpg.conf`に`quiet`の行がありません";
    assert lib.assertMsg (lib.elem "SSH_AUTH_SOCK=${sshSocket}" (
      linesOf environmentConf
    )) "`home-module.nix`の`environment.d`に`SSH_AUTH_SOCK=${sshSocket}`の行がありません";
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
        gpg_conf = gpgConf.source;
        user_tmpfiles = userTmpfiles.source;
        client_unit = "${clientService}.service";
      };
    };
}
