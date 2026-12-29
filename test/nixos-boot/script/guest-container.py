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

        # プロファイルが無い状態から、最初の世代が置かれてコンテナが起動することを見ます。
        machine.wait_for_unit(f"container@{name}.service")

        # 残すディレクトリに、中のユーザが書けることを見ます。
        # idmapか所有者の数値のIDが崩れると、評価は通ったまま中から書けなくなります。
        machine.succeed(
            f"{run} --uid={user} -- {sw}/sh -c '{sw}/touch $HOME/.guest-container-test'"
        )

        # ホスト側のユニットに`NoNewPrivileges`が残ると、
        # 評価は通ったまま中で権限が上がらなくなります。
        uid = machine.succeed(f"{run} --uid={user} -- {sudo} {sw}/id --user").strip()
        assert uid == "0", f"{name}の中のsudoがrootになれません: {uid}"

        # tailnetには繋がりませんが、
        # ユニットのハードニングとTUNのデバイスがコンテナの中で成り立つことは見られます。
        # `is-active`は1つでも動いていれば成功するので、まとめて渡さずに1つずつ見ます。
        for unit in ["sshd.socket", "tailscaled.service"]:
            machine.succeed(f"{run} -- {sw}/systemctl is-active {unit}")
