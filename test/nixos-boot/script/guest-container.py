from test_driver.machine import BaseMachine


def test(machine: BaseMachine, users: dict[str, str]) -> None:
    """`users`は、コンテナの名前から、中の通常のユーザの名前への対応です。"""
    # 中のシステムのコマンドの置き場所。
    # 中のsystemdは渡した`PATH`ではなく自分の既定の場所から実行ファイルを探すので、
    # 絶対パスで書きます。
    sw = "/run/current-system/sw/bin"
    sudo = "/run/wrappers/bin/sudo"

    for name, user in users.items():
        # 中のコマンドを、ホストから中のsystemdに頼んで動かします。
        run = f"systemd-run --machine={name} --pipe --wait --quiet --collect"
        profile = f"/nix/var/nix/profiles/per-container/{name}/system"

        # プロファイルが無い状態から、最初の世代が置かれてコンテナが起動することを見ます。
        machine.wait_for_unit(f"container@{name}.service")
        machine.succeed(f"test -x {profile}/init")

        # 残すディレクトリが、中のユーザの所有に見えることを見ます。
        # idmapか所有者の数値のIDが崩れると、評価は通ったまま中から書けなくなります。
        home = machine.succeed(f"{run} --uid={user} -- {sw}/sh -c 'echo $HOME'").strip()
        owner = machine.succeed(f"{run} -- {sw}/stat --format=%U {home}").strip()
        assert owner == user, f"{name}の{home}の所有者が{owner}に見えています"
        machine.succeed(
            f"{run} --uid={user} -- {sw}/touch {home}/.guest-container-test"
        )

        # ホスト側のユニットに`NoNewPrivileges`が残ると、
        # 評価は通ったまま中で権限が上がらなくなります。
        uid = machine.succeed(f"{run} --uid={user} -- {sudo} {sw}/id --user").strip()
        assert uid == "0", f"{name}の中のsudoがrootになれません: {uid}"

        machine.succeed(f"{run} -- {sw}/systemctl is-active sshd.socket")
        # ホスト鍵は最初の接続の前に作られるので、ここで作らせます。
        machine.succeed(f"{run} -- {sw}/systemctl start sshd-keygen.service")
        settings = machine.succeed(f"{run} -- {sw}/sshd -T").splitlines()
        # キーの大文字小文字はOpenSSHの版で変わるので、区別せずに探します。
        keys = [
            line.split(maxsplit=1)[1]
            for line in settings
            if line.lower().startswith("hostkey ")
        ]
        assert keys, f"{name}のsshdにホスト鍵の設定がありません: {settings}"
        for key in keys:
            mounted = machine.succeed(
                f"{run} -- {sw}/findmnt --noheadings --output=TARGET --target={key}"
            )
            assert mounted.strip() != "/", (
                f"{name}のホスト鍵{key}が、残すディレクトリの外にあります"
            )
            machine.succeed(f"{run} -- {sw}/test -s {key}")

        # tailnetには繋がりませんが、
        # ユニットのハードニングとTUNのデバイスがコンテナの中で成り立つことは見られます。
        machine.succeed(f"{run} -- {sw}/systemctl is-active tailscaled.service")
