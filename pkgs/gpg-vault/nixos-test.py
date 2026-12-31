import posixpath
import re
from collections.abc import Callable
from contextlib import AbstractContextManager
from dataclasses import dataclass

from nspawn_filesystem import path_in
from test_driver.machine import NspawnMachine

ASK_AGENT = 'gpg-connect-agent --no-autostart "getinfo version" /bye'
ASK_RESTRICTED = 'gpg-connect-agent --no-autostart "getinfo restricted" /bye'
SIGN = "echo test | gpg --batch --sign --armor | gpg --batch --verify"
DECRYPT = (
    "echo test | gpg --batch --trust-model always --encrypt --recipient test@example.com"
    " | gpg --batch --decrypt"
)
EXPORT_PRIVATE_KEY = "gpg --batch --export-secret-keys --armor test@example.com"
# dirmngrへ鍵の取得を頼みます。
# 誰も待ち受けていないポートを鍵サーバにするので、dirmngrに繋がった時もすぐに失敗します。
# ポートを書いているので、dirmngrは名前解決もしません。
# 英語のメッセージで見分けるので、ロケールを固定します。
RECEIVE_KEY = (
    "LC_ALL=C gpg --batch --keyserver hkp://[::1]:9"
    " --recv-keys 0000000000000000000000000000000000000000"
)
# loopbackへの切り替えだけをagentへ頼みます。
SET_LOOPBACK = 'gpg-connect-agent --no-autostart "OPTION pinentry-mode=loopback" /bye'


def generate_key(user_id: str) -> str:
    return (
        'gpg --batch --pinentry-mode loopback --passphrase ""'
        f" --quick-generate-key {user_id} default default never"
    )


def as_user(user: str, command: str) -> str:
    return f"runuser -u {user} -- sh -c 'cd && {command}'"


@dataclass(frozen=True)
class Env:
    """テストのマシンと、Nixから受け取った値をまとめたものです。

    各フィールドの意味は`test`のdocstringに書いています。
    """

    machine: NspawnMachine
    socket_dir: str
    public_socket_names: list[str]
    client_socket_links: dict[str, str]
    agent_socket_name: str
    extra_socket_name: str
    ssh_socket: str
    vault_home: str
    imported_user_id: str
    member: str
    member_uid: int
    outsider: str
    member_xdg_config_dir: str
    client_unit: str
    dirmngr_socket: str
    dirmngr_command: str

    @property
    def full_socket(self) -> str:
        """全てのコマンドを受け付けるソケット。"""
        return f"{self.socket_dir}/{self.agent_socket_name}"

    @property
    def runtime_dir(self) -> str:
        """グループに入ったユーザの`XDG_RUNTIME_DIR`。"""
        return f"/run/user/{self.member_uid}"

    @property
    def vault_parent(self) -> str:
        return posixpath.dirname(self.vault_home)

    @property
    def ask_full_socket(self) -> str:
        """ソケットを名指しして繋ぎます。"""
        return f'gpg-connect-agent --no-autostart -S {self.full_socket} "getinfo version" /bye'

    def as_vault(self, command: str) -> str:
        # gpg-vaultユーザは、自分のGNUPGHOMEから全てのコマンドを受け付けるソケットへ繋ぎます。
        return (
            f"runuser -u gpg-vault -- env GNUPGHOME={self.vault_home}"
            f" sh -c 'cd / && {command}'"
        )

    def as_member(self, command: str) -> str:
        return as_user(self.member, command)

    def point_to_vault(self, user: str) -> None:
        # モジュールが設定しないユーザのgpgを、手でagentの制限付きのソケットへ向けます。
        # gpgがソケットを探す場所は、`/run/user/<uid>`があるかで変わるので、gpg自身に聞きます。
        self.machine.succeed(
            as_user(
                user,
                "mkdir -m 700 -p .gnupg"
                " && echo no-autostart > .gnupg/gpg.conf"
                " && dir=$(gpgconf --list-dirs socketdir)"
                " && mkdir -m 700 -p $dir"
                f" && ln -sf {self.socket_dir}/{self.extra_socket_name}"
                f" $dir/{self.agent_socket_name}",
            )
        )

    def assert_stat(self, path: str, expected: str) -> None:
        stat = self.machine.succeed(f"stat -c '%U %G %a' {path}").strip()
        assert stat == expected, f"{path}: {stat}"

    def check_socket_permissions(self) -> None:
        for name in self.public_socket_names:
            self.assert_stat(f"{self.socket_dir}/{name}", "gpg-vault gpg-vault 660")
        self.assert_stat(self.full_socket, "gpg-vault gpg-vault 700")
        self.assert_stat(self.socket_dir, "gpg-vault gpg-vault 750")

    def assert_ssh_add_status(
        self, user: str, expected: int, socket: str | None = None
    ) -> None:
        # `ssh-add -l`は、agentに繋がって鍵が無ければ1、繋がらなければ2で終わります。
        socket = socket or self.ssh_socket
        status, _ = self.machine.execute(
            as_user(user, f"SSH_AUTH_SOCK={socket} ssh-add -l")
        )
        assert status == expected, f"{user}: {socket}: {status}"

    def fail_forbidden(self, command: str) -> str:
        # グループのユーザのコマンドが、agentに拒否されて失敗することを見ます。
        # 終了コードだけでは、ファイルが読めないような別の理由の失敗と見分けられません。
        status, output = self.machine.execute(self.as_member(f"( {command} ) 2>&1"))
        assert status != 0, f"{command}: {output}"
        assert "Forbidden" in output, f"{command}: {output}"
        return output

    def is_connected(self, command: str) -> bool:
        """`getinfo version`を頼む`command`が、agentに繋がるかを返します。"""
        # `gpg-connect-agent`は繋げなくても0で終わるので、agentの応答があるかで見ます。
        _, output = self.machine.execute(command)
        return any(line.startswith("D ") for line in output.splitlines())

    def is_restricted(self, command: str) -> bool:
        """`getinfo restricted`を頼む`command`の繋いだソケットが、制限付きかを返します。"""
        # 制限付きの時だけ、agentはOKを返します。
        _, output = self.machine.execute(command)
        return "OK" in output.splitlines()

    def secret_key_count(self) -> int:
        key_dir = path_in(self.machine, f"{self.vault_home}/private-keys-v1.d")
        return len(list(key_dir.iterdir()))

    def fingerprint(self, user_id: str) -> str:
        # 鍵の一覧では、主鍵のフィンガープリントが16進数だけの行として出ます。
        # v4の鍵はSHA-1で40桁、v5とv6の鍵はSHA-256で64桁です。
        listing = self.machine.succeed(
            self.as_vault(f"gpg --batch --list-keys {user_id}")
        )
        match = re.search(r"^\s*([0-9A-F]{40}|[0-9A-F]{64})$", listing, re.MULTILINE)
        # 一覧の形が変わって取れなくなった時に、gpgが何を出したのかを見せます。
        assert match, listing
        return match.group(1)


def check_imported_public_key(env: Env) -> None:
    env.machine.succeed(
        f"runuser -u gpg-vault -- env GNUPGHOME={env.vault_home}"
        f" gpg --batch --no-autostart --list-keys {env.imported_user_id}"
    )


def check_member_links(env: Env) -> None:
    # 実機ではlingerで起動したユーザマネージャのtmpfilesがリンクを置きます。
    # コンテナの中ではユーザマネージャがPAMで失敗して起動しないので、
    # ユーザマネージャと同じく、ユーザごとのプロファイルの設定の場所を見せてtmpfilesを動かします。
    env.machine.succeed(
        env.as_member(
            f"XDG_RUNTIME_DIR={env.runtime_dir}"
            f" XDG_CONFIG_DIRS={env.member_xdg_config_dir}"
            " systemd-tmpfiles --user --create"
        )
    )
    for name, vault_name in env.client_socket_links.items():
        link = f"{env.runtime_dir}/gnupg/{name}"
        target = str(path_in(env.machine, link).readlink())
        assert target == f"{env.socket_dir}/{vault_name}", f"{name}: {target}"


def check_vault_generates_key(env: Env) -> None:
    env.machine.succeed(env.as_vault(generate_key("test@example.com")))
    # ユーザの`~/.gnupg`は、実機ではhome-managerが空の`common.conf`と一緒に作ります。
    # gpgが自分で作ると`common.conf`に`use-keyboxd`を書き、
    # `no-autostart`のためにkeyboxdを起動できず公開鍵を読み書きできなくなります。
    env.machine.succeed(
        env.as_member("mkdir -m 700 -p .gnupg && touch .gnupg/common.conf")
    )
    # 通常ユーザの側には公開鍵だけを渡します。
    env.machine.succeed(
        env.as_vault("gpg --batch --export --armor test@example.com")
        + " > /tmp/test-public.asc"
    )
    env.machine.succeed(env.as_member("gpg --batch --import /tmp/test-public.asc"))


def check_member_signs_and_decrypts(env: Env) -> None:
    # このユーザのgpgは、モジュールが置いたリンクと全体の`gpg.conf`だけでagentへ繋ぎます。
    # テストはこのユーザの`~/.gnupg`に`gpg.conf`を置かないので、
    # リンクの先が`socket_dir`からずれたり、全体の設定がこのユーザに効かなくなったりすると、
    # 署名が通らなくなるか、警告が出ます。
    assert env.is_restricted(env.as_member(ASK_RESTRICTED))
    output = env.machine.succeed(env.as_member(f"( {SIGN} ) 2>&1"))
    # 秘密鍵の一覧を取る近道が拒否された警告は、全体の`gpg.conf`の`quiet`で出なくなります。
    assert "Forbidden" not in output, output
    decrypted = env.machine.succeed(env.as_member(DECRYPT))
    assert decrypted == "test\n", decrypted


def receive_key_output(env: Env) -> str:
    status, output = env.machine.execute(env.as_member(f"( {RECEIVE_KEY} ) 2>&1"))
    assert status != 0, output
    return output


def check_member_reaches_dirmngr(env: Env) -> None:
    # 全体の`gpg.conf`の`no-autostart`はdirmngrの起動も止めるので、
    # ソケットで待ち受けるものが無ければ、gpgはdirmngrに繋げずに失敗します。
    output = receive_key_output(env)
    assert "No dirmngr" in output, output
    # 実機ではユーザマネージャが、ソケットへの接続でユニットのコマンドを起動します。
    # コンテナの中ではユーザマネージャが起動しないので、
    # ユニットに書いたソケットの場所とコマンドを、システムのsystemdにこのユーザとして繋がせます。
    env.machine.succeed(
        f"systemd-run --unit=member-dirmngr --uid={env.member}"
        f" --socket-property=ListenStream={env.dirmngr_socket}"
        f" --socket-property=SocketUser={env.member}"
        " --socket-property=SocketMode=0600"
        f" {env.dirmngr_command}"
    )
    # 接続があるまでは起動しません。
    env.machine.fail("systemctl is-active member-dirmngr.service")
    # dirmngrに繋がって、鍵サーバへの接続で失敗するようになります。
    output = receive_key_output(env)
    assert "No dirmngr" not in output, output
    assert "keyserver receive failed" in output, output
    env.machine.succeed("systemctl is-active member-dirmngr.service")


def check_member_cannot_move_keys(env: Env) -> None:
    output = env.fail_forbidden(EXPORT_PRIVATE_KEY)
    assert "PRIVATE KEY" not in output, output
    env.fail_forbidden(generate_key("other@example.com"))
    # 同じ操作がgpg-vaultユーザからは通るので、拒否の理由はソケットの制限です。
    env.machine.succeed(env.as_vault(EXPORT_PRIVATE_KEY) + " > /tmp/test-secret.asc")
    # テストのマシンの中のファイルなので、他のプログラムに先回りされることはありません。
    exported = path_in(env.machine, "/tmp/test-secret.asc").read_text()  # noqa: S108
    assert "PRIVATE KEY" in exported, exported
    env.fail_forbidden("gpg --batch --import /tmp/test-secret.asc")


def check_member_cannot_change_keys(env: Env) -> None:
    before = env.secret_key_count()
    fingerprint = env.fingerprint("test@example.com")
    env.fail_forbidden(f"gpg --batch --yes --delete-secret-keys {fingerprint}")
    env.fail_forbidden("gpg --batch --passwd test@example.com")
    # loopbackへの切り替えそのものも拒否されます。
    # gpgのコマンドでは他の操作の拒否と見分けられないので、agentへ切り替えだけを頼みます。
    output = env.machine.succeed(env.as_member(f"( {SET_LOOPBACK} ) 2>&1"))
    errors = [line for line in output.splitlines() if line.startswith("ERR ")]
    assert errors and "Forbidden" in errors[0], output
    # 全てのコマンドを受け付けるソケットでは、同じ切り替えが通ります。
    output = env.machine.succeed(env.as_vault(SET_LOOPBACK))
    assert output.splitlines() == ["OK"], output
    # 拒否された後も、秘密鍵はvaultに残っていて使えます。
    after = env.secret_key_count()
    assert before == after and after > 0, f"{before} -> {after}"
    env.machine.succeed(env.as_vault("gpg --batch --list-secret-keys test@example.com"))
    env.machine.succeed(env.as_member(SIGN))


def check_full_socket_closed(env: Env) -> None:
    # 全てのコマンドを受け付けるソケットへは、名指ししても繋げません。
    assert not env.is_connected(env.as_member(env.ask_full_socket))
    assert env.is_connected(env.as_vault(env.ask_full_socket))
    # 全てのコマンドを受け付けるソケットは制限付きと答えないので、
    # `is_restricted`は、制限付きのソケットに繋いだ時にだけ成り立ちます。
    assert not env.is_restricted(env.as_vault(ASK_RESTRICTED))


def check_secret_keys_only_in_vault(env: Env) -> None:
    assert env.secret_key_count() > 0
    env.machine.fail(env.as_member(f"ls {env.vault_home}"))
    env.machine.fail(env.as_member(f"ls {env.vault_parent}"))
    # 上の`ls`の失敗は、一番外のディレクトリが閉じているだけで成り立ちます。
    # 中のディレクトリも個別に閉じていることを、権限を直に見て確かめます。
    for path in [
        env.vault_parent,
        env.vault_home,
        f"{env.vault_home}/private-keys-v1.d",
    ]:
        env.assert_stat(path, "gpg-vault gpg-vault 700")
    env.machine.fail(env.as_member("ls .gnupg/private-keys-v1.d/*.key"))


def check_outsider_cannot_connect(env: Env) -> None:
    env.point_to_vault(env.outsider)
    assert not env.is_connected(as_user(env.outsider, ASK_AGENT))
    # 繋げる側では同じコマンドが通るので、失敗の理由は権限です。
    assert env.is_connected(env.as_member(ASK_AGENT))


def check_ssh_socket(env: Env) -> None:
    # sshcontrolのkeygripはダミーなので、繋がっても鍵は出ません。
    env.assert_ssh_add_status(env.member, 1)
    env.assert_ssh_add_status(env.outsider, 2)
    # モジュールが`SSH_AUTH_SOCK`に入れる、標準の場所のリンクからも繋がります。
    env.assert_ssh_add_status(
        env.member, 1, f"{env.runtime_dir}/gnupg/{posixpath.basename(env.ssh_socket)}"
    )


def check_restart(env: Env) -> None:
    # 設定を変えた時は`restartTriggers`で再起動されるので、実際にも通る経路です。
    # リダイレクトのファイルが残ることと、`ExecStartPost`のchmodが毎回効くことを見ます。
    env.machine.succeed("systemctl restart gpg-vault-agent.service")
    env.check_socket_permissions()
    assert env.is_connected(env.as_member(ASK_AGENT))
    assert env.is_restricted(env.as_member(ASK_RESTRICTED))
    env.machine.succeed(env.as_member(SIGN))
    env.assert_ssh_add_status(env.member, 1)


def check_client_unit_starts_agent(env: Env) -> None:
    # agentを止めておいて、接続するユニットだけを起動します。
    # agentが引き込まれないか、順序が付いていなければ、接続に失敗してユニットが失敗します。
    env.machine.succeed("systemctl stop gpg-vault-agent.service")
    env.machine.fail("systemctl is-active gpg-vault-agent.service")
    env.machine.succeed(f"systemctl start {env.client_unit}")
    env.machine.succeed("systemctl is-active gpg-vault-agent.service")


# 前のトピックが作った鍵やリンクを後のトピックが使うので、この順に実行します。
TOPICS: list[tuple[str, Callable[[Env], None]]] = [
    ("公開鍵をvault側のpubringへ取り込む", check_imported_public_key),
    (
        "公開するソケットだけがgpg-vaultグループに開いている",
        Env.check_socket_permissions,
    ),
    (
        "グループのユーザのtmpfilesがソケットへのリンクを置く",
        check_member_links,
    ),
    (
        "gpg-vaultユーザは全てのコマンドを受け付けるソケット経由で鍵を作れる",
        check_vault_generates_key,
    ),
    (
        "グループのユーザは制限付きのソケット経由で署名と復号をできる",
        check_member_signs_and_decrypts,
    ),
    (
        "グループのユーザのgpgは、ソケットから起動したdirmngrへ繋がる",
        check_member_reaches_dirmngr,
    ),
    (
        "グループのユーザからの秘密鍵のエクスポートとインポートと鍵の生成は拒否される",
        check_member_cannot_move_keys,
    ),
    (
        "グループのユーザからの鍵の削除とパスフレーズの変更は拒否される",
        check_member_cannot_change_keys,
    ),
    (
        "全てのコマンドを受け付けるソケットへはグループのユーザも繋げない",
        check_full_socket_closed,
    ),
    ("秘密鍵のファイルはvaultの中にだけある", check_secret_keys_only_in_vault),
    ("グループの外のユーザはソケットへ繋げない", check_outsider_cannot_connect),
    ("SSHのソケットもグループのユーザにだけ応答する", check_ssh_socket),
    ("agentを再起動してもソケットが同じ場所に同じ権限でできる", check_restart),
    (
        "clientUnitsのユニットを起動すると、agentが先に起動する",
        check_client_unit_starts_agent,
    ),
]


def test(
    machine: NspawnMachine,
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
    member_xdg_config_dir: str,
    client_unit: str,
    dirmngr_socket: str,
    dirmngr_command: str,
) -> None:
    """秘密鍵をgpg-vaultユーザへ隔離するagentを、実際のユニットを動かして確かめます。

    ソケットの場所と名前は、パッケージとモジュールが決めた値をそのまま受け取ります。
    `client_socket_links`は、ユーザの側のソケットの名前から、vaultの側の名前への対応です。
    `vault_home`は、vaultのGNUPGHOMEです。
    `imported_user_id`は、vault側のpubringへ取り込ませた公開鍵のユーザIDです。
    `member`はgpg-vaultグループに入れたユーザで、`outsider`は入れていないユーザです。
    `member_xdg_config_dir`は、`member`のユーザマネージャが設定を探す、ユーザごとのプロファイルの場所です。
    `client_unit`は、`clientUnits`に入れた、agentへ接続するユニットです。
    `dirmngr_socket`と`dirmngr_command`は、
    `member`のユーザのユニットがdirmngrを待ち受けるソケットと、接続で起動するコマンドです。
    """
    env = Env(
        machine=machine,
        socket_dir=socket_dir,
        public_socket_names=public_socket_names,
        client_socket_links=client_socket_links,
        agent_socket_name=agent_socket_name,
        extra_socket_name=extra_socket_name,
        ssh_socket=ssh_socket,
        vault_home=vault_home,
        imported_user_id=imported_user_id,
        member=member,
        member_uid=member_uid,
        outsider=outsider,
        member_xdg_config_dir=member_xdg_config_dir,
        client_unit=client_unit,
        dirmngr_socket=dirmngr_socket,
        dirmngr_command=dirmngr_command,
    )
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("gpg-vault-agent.service")
    # lingerのユーザの`/run/user/<uid>`ができるのを待ちます。
    machine.wait_for_file(env.runtime_dir)
    for name, check in TOPICS:
        with subtest(name):
            check(env)
