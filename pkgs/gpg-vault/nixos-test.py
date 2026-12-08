import posixpath
import re
from collections.abc import Callable
from contextlib import AbstractContextManager

from test_driver.machine import BaseMachine


def as_user(user: str, command: str) -> str:
    return f"runuser -u {user} -- sh -c 'cd && {command}'"


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    socket_dir: str,
    public_socket_names: list[str],
    client_socket_links: dict[str, str],
    agent_socket_name: str,
    extra_socket_name: str,
    ssh_socket: str,
    vault_home: str,
    imported_user_id: str,
    member: str,
    member_uid: int,
    outsider: str,
    gpg_conf: str,
    user_tmpfiles: str,
    client_unit: str,
) -> None:
    """秘密鍵をgpg-vaultユーザへ隔離するagentを、実際のユニットを動かして確かめます。

    ソケットの場所と名前は、パッケージとモジュールが決めた値をそのまま受け取ります。
    `client_socket_links`は、ユーザの側のソケットの名前から、vaultの側の名前への対応です。
    `vault_home`は、vaultのGNUPGHOMEです。
    `imported_user_id`は、vault側のpubringへ取り込ませた公開鍵のユーザIDです。
    `member`はgpg-vaultグループに入れたユーザで、`outsider`は入れていないユーザです。
    `gpg_conf`と`user_tmpfiles`は、`home-module.nix`から出てきたファイルです。
    `client_unit`は、`clientUnits`に入れた、agentへ接続するユニットです。
    """
    # 全てのコマンドを受け付けるソケット。
    full_socket = f"{socket_dir}/{agent_socket_name}"
    # グループに入ったユーザの`XDG_RUNTIME_DIR`。
    runtime_dir = f"/run/user/{member_uid}"
    vault_parent = posixpath.dirname(vault_home)

    def as_vault(command: str) -> str:
        # gpg-vaultユーザは、自分のGNUPGHOMEから全てのコマンドを受け付けるソケットへ繋ぎます。
        return f"runuser -u gpg-vault -- env GNUPGHOME={vault_home} sh -c 'cd / && {command}'"

    def point_to_vault(user: str) -> None:
        # home-managerを使わないユーザのgpgを、手でagentの制限付きのソケットへ向けます。
        # gpgがソケットを探す場所は、`/run/user/<uid>`があるかで変わるので、gpg自身に聞きます。
        machine.succeed(
            as_user(
                user,
                "mkdir -m 700 -p .gnupg"
                " && echo no-autostart > .gnupg/gpg.conf"
                " && dir=$(gpgconf --list-dirs socketdir)"
                " && mkdir -m 700 -p $dir"
                f" && ln -sf {socket_dir}/{extra_socket_name} $dir/{agent_socket_name}",
            )
        )

    def check_socket_permissions() -> None:
        for name in public_socket_names:
            stat = machine.succeed(f"stat -c '%U %G %a' {socket_dir}/{name}").strip()
            assert stat == "gpg-vault gpg-vault 660", f"{name}: {stat}"
        stat = machine.succeed(f"stat -c '%U %G %a' {full_socket}").strip()
        assert stat == "gpg-vault gpg-vault 700", f"{agent_socket_name}: {stat}"
        stat = machine.succeed(f"stat -c '%U %G %a' {socket_dir}").strip()
        assert stat == "gpg-vault gpg-vault 750", stat

    def ssh_add_status(user: str) -> int:
        # `ssh-add -l`は、agentに繋がって鍵が無ければ1、繋がらなければ2で終わります。
        status, _ = machine.execute(
            as_user(user, f"SSH_AUTH_SOCK={ssh_socket} ssh-add -l")
        )
        return status

    def fail_forbidden(command: str) -> str:
        # グループのユーザのコマンドが、agentに拒否されて失敗することを見ます。
        # 終了コードだけでは、ファイルが読めないような別の理由の失敗と見分けられません。
        status, output = machine.execute(as_user(member, f"( {command} ) 2>&1"))
        assert status != 0, f"{command}: {output}"
        assert "Forbidden" in output, f"{command}: {output}"
        return output

    # `gpg-connect-agent`は繋げなくても0で終わるので、agentの応答があるかで見ます。
    ask_agent = (
        'gpg-connect-agent --no-autostart "getinfo version" /bye | grep --quiet "^D "'
    )
    # 繋いだソケットが制限付きなら、agentは`getinfo restricted`にOKを返します。
    ask_restricted = (
        'gpg-connect-agent --no-autostart "getinfo restricted" /bye'
        " | grep --line-regexp OK"
    )
    # ソケットを名指しして繋ぎます。
    ask_full_socket = (
        f'gpg-connect-agent --no-autostart -S {full_socket} "getinfo version" /bye'
        ' | grep --quiet "^D "'
    )
    sign = "echo test | gpg --batch --sign --armor | gpg --batch --verify"
    decrypt = (
        "echo test | gpg --batch --trust-model always --encrypt --recipient test@example.com"
        " | gpg --batch --decrypt | grep --line-regexp test"
    )
    generate_key = (
        'gpg --batch --pinentry-mode loopback --passphrase ""'
        " --quick-generate-key {} default default never"
    )

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("gpg-vault-agent.service")
    # lingerのユーザの`/run/user/<uid>`ができるのを待ちます。
    machine.wait_until_succeeds(f"test -d {runtime_dir}")

    with subtest("公開鍵をvault側のpubringへ取り込む"):
        machine.succeed(
            f"runuser -u gpg-vault -- env GNUPGHOME={vault_home}"
            f" gpg --batch --no-autostart --list-keys {imported_user_id}"
        )

    with subtest("公開するソケットだけがgpg-vaultグループに開いている"):
        check_socket_permissions()

    with subtest("home-module.nixの規則がソケットへのリンクを置く"):
        # home-managerの有効化の代わりに、生成された`gpg.conf`とユーザのtmpfilesの規則を適用します。
        machine.succeed(
            as_user(
                member,
                "mkdir -m 700 -p .gnupg"
                f" && ln -sf {gpg_conf} .gnupg/gpg.conf"
                f" && XDG_RUNTIME_DIR={runtime_dir}"
                f" systemd-tmpfiles --user --create {user_tmpfiles}",
            )
        )
        for name, vault_name in client_socket_links.items():
            target = machine.succeed(f"readlink {runtime_dir}/gnupg/{name}").strip()
            assert target == f"{socket_dir}/{vault_name}", f"{name}: {target}"

    with subtest("gpg-vaultユーザは全てのコマンドを受け付けるソケット経由で鍵を作れる"):
        machine.succeed(as_vault(generate_key.format("test@example.com")))
        # 通常ユーザの側には公開鍵だけを渡します。
        machine.succeed(
            as_vault("gpg --batch --export --armor test@example.com")
            + " > /tmp/test-public.asc"
        )
        machine.succeed(as_user(member, "gpg --batch --import /tmp/test-public.asc"))

    with subtest("グループのユーザは制限付きのソケット経由で署名と復号をできる"):
        # このユーザのgpgは、上で適用した`home-module.nix`のリンクと設定だけでagentへ繋ぎます。
        machine.succeed(as_user(member, ask_restricted))
        output = machine.succeed(as_user(member, f"( {sign} ) 2>&1"))
        # 秘密鍵の一覧を取る近道が拒否された警告は、`home-module.nix`の`quiet`で出なくなります。
        assert "Forbidden" not in output, output
        machine.succeed(as_user(member, decrypt))

    with subtest(
        "グループのユーザからの秘密鍵のエクスポートとインポートと鍵の生成は拒否される"
    ):
        output = fail_forbidden(
            "gpg --batch --export-secret-keys --armor test@example.com"
        )
        assert "PRIVATE KEY" not in output, output
        fail_forbidden(generate_key.format("other@example.com"))
        # 同じ操作がgpg-vaultユーザからは通るので、拒否の理由はソケットの制限です。
        machine.succeed(
            as_vault("gpg --batch --export-secret-keys --armor test@example.com")
            + " > /tmp/test-secret.asc"
        )
        machine.succeed("grep --quiet 'PRIVATE KEY' /tmp/test-secret.asc")
        fail_forbidden("gpg --batch --import /tmp/test-secret.asc")

    with subtest("グループのユーザからの鍵の削除とパスフレーズの変更は拒否される"):
        count_secret_keys = f"ls {vault_home}/private-keys-v1.d | wc -l"
        before = machine.succeed(count_secret_keys).strip()
        # 鍵の一覧では、主鍵のフィンガープリントが16進数だけの行として出ます。
        # v4の鍵はSHA-1で40桁、v5とv6の鍵はSHA-256で64桁です。
        listing = machine.succeed(as_vault("gpg --batch --list-keys test@example.com"))
        match = re.search(r"^\s*([0-9A-F]{40}|[0-9A-F]{64})$", listing, re.MULTILINE)
        # 一覧の形が変わって取れなくなった時に、gpgが何を出したのかを見せます。
        assert match, listing
        fingerprint = match.group(1)
        fail_forbidden(f"gpg --batch --yes --delete-secret-keys {fingerprint}")
        fail_forbidden("gpg --batch --passwd test@example.com")
        # loopbackへの切り替えそのものも拒否されます。
        # gpgのコマンドでは他の操作の拒否と見分けられないので、agentへ切り替えだけを頼みます。
        set_loopback = (
            'gpg-connect-agent --no-autostart "OPTION pinentry-mode=loopback" /bye'
        )
        output = machine.succeed(as_user(member, f"( {set_loopback} ) 2>&1"))
        errors = [line for line in output.splitlines() if line.startswith("ERR ")]
        assert errors and "Forbidden" in errors[0], output
        # 全てのコマンドを受け付けるソケットでは、同じ切り替えが通ります。
        output = machine.succeed(as_vault(set_loopback))
        assert output.splitlines() == ["OK"], output
        # 拒否された後も、秘密鍵はvaultに残っていて使えます。
        after = machine.succeed(count_secret_keys).strip()
        assert before == after and int(after) > 0, f"{before} -> {after}"
        machine.succeed(as_vault("gpg --batch --list-secret-keys test@example.com"))
        machine.succeed(as_user(member, sign))

    with subtest("全てのコマンドを受け付けるソケットへはグループのユーザも繋げない"):
        # 全てのコマンドを受け付けるソケットへは、名指ししても繋げません。
        machine.fail(as_user(member, ask_full_socket))
        machine.succeed(as_vault(ask_full_socket))
        # 全てのコマンドを受け付けるソケットでは`getinfo restricted`が通らないので、
        # 上の`ask_restricted`の成功は、制限付きのソケットに繋いだ時にだけ成り立ちます。
        machine.fail(as_vault(ask_restricted))

    with subtest("秘密鍵のファイルはvaultの中にだけある"):
        machine.succeed(f'test -n "$(ls {vault_home}/private-keys-v1.d)"')
        machine.fail(as_user(member, f"ls {vault_home}"))
        machine.fail(as_user(member, f"ls {vault_parent}"))
        # 上の`ls`の失敗は、一番外のディレクトリが閉じているだけで成り立ちます。
        # 中のディレクトリも個別に閉じていることを、権限を直に見て確かめます。
        for path in [vault_parent, vault_home, f"{vault_home}/private-keys-v1.d"]:
            stat = machine.succeed(f"stat -c '%U %G %a' {path}").strip()
            assert stat == "gpg-vault gpg-vault 700", f"{path}: {stat}"
        machine.fail(as_user(member, "ls .gnupg/private-keys-v1.d/*.key"))

    with subtest("グループの外のユーザはソケットへ繋げない"):
        point_to_vault(outsider)
        machine.fail(as_user(outsider, ask_agent))
        # 繋げる側では同じコマンドが通るので、失敗の理由は権限です。
        machine.succeed(as_user(member, ask_agent))

    with subtest("SSHのソケットもグループのユーザにだけ応答する"):
        # sshcontrolのkeygripはダミーなので、繋がっても鍵は出ません。
        status = ssh_add_status(member)
        assert status == 1, f"{member}: {status}"
        status = ssh_add_status(outsider)
        assert status == 2, f"{outsider}: {status}"

    with subtest("agentを再起動してもソケットが同じ場所に同じ権限でできる"):
        # 設定を変えた時は`restartTriggers`で再起動されるので、実際にも通る経路です。
        # リダイレクトのファイルが残ることと、`ExecStartPost`のchmodが毎回効くことを見ます。
        machine.succeed("systemctl restart gpg-vault-agent.service")
        check_socket_permissions()
        machine.succeed(as_user(member, ask_agent))
        machine.succeed(as_user(member, ask_restricted))
        machine.succeed(as_user(member, sign))
        status = ssh_add_status(member)
        assert status == 1, f"{member}: {status}"

    with subtest("clientUnitsのユニットを起動すると、agentが先に起動する"):
        # agentを止めておいて、接続するユニットだけを起動します。
        # agentが引き込まれないか、順序が付いていなければ、接続に失敗してユニットが失敗します。
        machine.succeed("systemctl stop gpg-vault-agent.service")
        machine.fail("systemctl is-active gpg-vault-agent.service")
        machine.succeed(f"systemctl start {client_unit}")
        machine.succeed("systemctl is-active gpg-vault-agent.service")
