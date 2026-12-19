import datetime
import itertools
import re
import shlex
import time
from collections.abc import Callable
from contextlib import AbstractContextManager
from dataclasses import dataclass

from test_driver.machine import BaseMachine

# 画面やファイルが現れるのを待つ長さ。
# 既定の15分は、pinentryが出なかった時に待つには長すぎます。
WAIT = datetime.timedelta(seconds=60)


@dataclass(frozen=True)
class Scratch:
    """テストのマシンと、その中に作る鍵束の場所です。

    `user`は、コマンドを動かす一般ユーザです。
    `passphrase`は、主鍵のパスフレーズです。
    `display`は、Qtのpinentryを出すXvfbの画面です。
    """

    machine: BaseMachine
    user: str
    passphrase: str
    display: str

    @property
    def home(self) -> str:
        return f"/home/{self.user}"

    @property
    def gnupg_home(self) -> str:
        # 主鍵の秘密鍵を置く鍵束。
        return f"{self.home}/offline"

    @property
    def public_key(self) -> str:
        return f"{self.home}/key/test-public-key.asc"

    @property
    def holders(self) -> str:
        return f"{self.home}/key/holders.json"

    def as_user(self, command: str) -> str:
        # `runuser`は`HOME`を変えないので、tmuxやgpgが迷わないように明示します。
        # 画面の有無は場面ごとに決めるので、受け継いだ`DISPLAY`は消しておきます。
        return (
            f"runuser -u {self.user} --"
            f" env -u DISPLAY -u WAYLAND_DISPLAY HOME={self.home}"
            f" sh -c {shlex.quote(command)}"
        )

    def offline_gpg(self, arguments: str) -> str:
        # 主鍵の鍵束で、パスフレーズを標準入力から渡してgpgを呼びます。
        return self.as_user(
            f"printf '%s\\n' {shlex.quote(self.passphrase)}"
            f" | gpg --homedir {self.gnupg_home} --batch"
            f" --pinentry-mode loopback --passphrase-fd 0 {arguments}"
        )

    def fingerprints(self, listing: str) -> list[str]:
        # gpgのコロン区切りの一覧を出すコマンドから、フィンガープリントを順に取ります。
        return self.machine.succeed(
            self.as_user(f"{listing} | grep '^fpr' | cut -d: -f10")
        ).split()

    def held_by(self, holder: str) -> list[str]:
        return self.machine.succeed(
            f"jq -r --arg holder {holder} '.holders[$holder].keys[]' {self.holders}"
        ).split()

    def secret_subkeys(self, path: str) -> list[str]:
        # 書き出した秘密鍵のファイルにある副鍵のフィンガープリント。
        records = self.machine.succeed(
            self.as_user(
                f"gpg --homedir {self.gnupg_home} --batch --with-colons --show-keys {path}"
            )
        ).splitlines()
        return [
            fingerprint.split(":")[9]
            for kind, fingerprint in itertools.pairwise(records)
            if kind.startswith("ssb:") and fingerprint.startswith("fpr:")
        ]

    def agent_is_stopped(self) -> None:
        # 鍵束のagentは、コマンドが終わる時に止まります。
        self.machine.fail(
            self.as_user(
                f"gpg-connect-agent --homedir {self.gnupg_home} --no-autostart"
                # agentが居なくても成功で終わるので、応答の行があるかで見ます。
                " 'getinfo pid' /bye | grep '^D '"
            )
        )


@dataclass(frozen=True)
class Terminal:
    """コマンドを動かして、キーを送り、画面を読むtmuxのセッションです。"""

    scratch: Scratch
    session: str

    def start(self, command: str) -> None:
        self.scratch.machine.succeed(
            self.scratch.as_user(
                f"tmux -u new-session -d -s {self.session} -x 120 -y 40"
            ),
            self.scratch.as_user(
                f"tmux send-keys -t {self.session} {shlex.quote(command)} Enter"
            ),
        )

    def type_line(self, text: str) -> None:
        self.scratch.machine.succeed(
            self.scratch.as_user(
                f"tmux send-keys -t {self.session} -l {shlex.quote(text)}"
            ),
            self.scratch.as_user(f"tmux send-keys -t {self.session} Enter"),
        )

    def screen(self) -> str:
        return self.scratch.machine.succeed(
            self.scratch.as_user(f"tmux capture-pane -p -t {self.session}")
        )

    def wait_for(self, pattern: str) -> str:
        # 画面に正規表現の`pattern`に合うものが出るのを待って、その時の画面を返します。
        # 出なければ、何が出ていたかが分かるように、画面を添えて失敗にします。
        for _ in range(60):
            screen = self.screen()
            if re.search(pattern, screen):
                return screen
            time.sleep(1)
        message = f"画面に{pattern!r}が出ませんでした:\n{self.screen()}"
        raise AssertionError(message)

    def wait_for_success(self) -> None:
        # コマンドの後ろに付けた`echo EXIT=$?`の出力を待ちます。
        # 打ち込んだコマンドの方には数字が続かないので、出力だけに合います。
        screen = self.wait_for(r"EXIT=\d")
        print(screen)
        assert "EXIT=0" in screen, "コマンドが失敗しました"


def prepare(scratch: Scratch) -> str:
    """主鍵と暗号の副鍵のある鍵束と、公開鍵のファイルと`holders.json`を作ります。

    暗号の副鍵のフィンガープリントを返します。
    その副鍵は`old`というholderが持っていることにします。
    """
    machine = scratch.machine
    home = scratch.gnupg_home
    machine.succeed(
        scratch.as_user(f"mkdir -m 700 {home} && mkdir {scratch.home}/key"),
        # 全体の`no-autostart`が効いているので、agentは自分で起動します。
        scratch.as_user(f"gpgconf --homedir {home} --launch gpg-agent"),
        scratch.offline_gpg(
            "--quick-gen-key 'Scratch <scratch@example.com>' ed25519 cert 5y"
        ),
    )
    [primary] = scratch.fingerprints(
        f"gpg --homedir {home} --batch --with-colons --list-keys"
    )
    machine.succeed(
        scratch.offline_gpg(f"--quick-add-key {primary} cv25519 encr 5y"),
        scratch.as_user(
            f"gpg --homedir {home} --batch --armor --export {primary} > {scratch.public_key}"
        ),
        scratch.as_user(f"gpgconf --homedir {home} --kill gpg-agent"),
    )
    [_, encryption] = scratch.fingerprints(
        f"gpg --homedir {home} --batch --with-colons --show-keys {scratch.public_key}"
    )
    machine.succeed(
        scratch.as_user(
            f"jq -n --arg key {encryption} '{{holders: {{old: {{keys: [$key]}}}}}}'"
            f" > {scratch.holders}"
        )
    )
    # 全体の`no-autostart`が効いていて、gpgはagentを自分では起動しません。
    machine.fail(scratch.offline_gpg(f"--quick-add-key {primary} ed25519 sign 1y"))
    return encryption


def issue_with_curses(scratch: Scratch, encryption: str) -> None:
    """cursesのpinentryへtmuxから入力して、副鍵を発行します。"""
    machine = scratch.machine
    secret = f"{scratch.home}/curses.asc"
    terminal = Terminal(scratch, "curses")
    # `DISPLAY`が無いので、cursesのpinentryが選ばれます。
    terminal.start(
        f"gpg-earendel issue --homedir {scratch.gnupg_home}"
        " --holder curses --create-holder"
        " --capability sign --capability auth --with-encrypt"
        f" --output {secret} {scratch.public_key}; echo EXIT=$?"
    )
    terminal.wait_for("Passphrase")
    # 誤ったパスフレーズを入れると、鍵束を書き換える前に聞き直されます。
    terminal.type_line("wrong")
    terminal.wait_for("パスフレーズが誤っています")
    terminal.type_line(scratch.passphrase)
    terminal.wait_for_success()

    issued = machine.succeed(
        "jq -r '.certificates[0].subkeys[]"
        " | [.fingerprint, .algorithm.name, (.length | tostring),"
        ' (.capabilities | to_entries | map(select(.value) | .key) | join(","))]'
        f' | join(" ")\' {scratch.home}/key/test-public-key.json'
    ).splitlines()
    assert [line.split()[1:] for line in issued] == [
        ["ECDH", "255", "encrypt"],
        ["RSA", "4096", "sign"],
        ["RSA", "4096", "authenticate"],
    ], f"発行された副鍵が期待と違います: {issued}"
    fingerprints = [line.split()[0] for line in issued]
    assert fingerprints[0] == encryption
    assert scratch.held_by("curses") == fingerprints
    assert scratch.held_by("old") == [encryption]
    assert scratch.secret_subkeys(secret) == fingerprints
    scratch.agent_is_stopped()


def export_without_reachable_display(scratch: Scratch, encryption: str) -> None:
    """繋がらない`DISPLAY`が残っていても、cursesのpinentryへ切り替えて書き出します。

    moshやtmuxの中では、画面へ繋がらないのに`DISPLAY`だけが残っていることがあります。
    """
    secret = f"{scratch.home}/fallback.asc"
    terminal = Terminal(scratch, "fallback")
    terminal.start(
        f"DISPLAY=:99 gpg-earendel export --homedir {scratch.gnupg_home} --holder old"
        f" --output {secret} {scratch.public_key}; echo EXIT=$?"
    )
    terminal.wait_for("Passphrase")
    terminal.type_line(scratch.passphrase)
    terminal.wait_for_success()
    assert scratch.secret_subkeys(secret) == [encryption]


def export_with_qt(scratch: Scratch, encryption: str) -> None:
    """Qtのpinentryへxdotoolから入力して、秘密鍵を書き出します。"""
    machine = scratch.machine
    home = scratch.home
    secret = f"{home}/qt.asc"
    on_display = f"env DISPLAY={scratch.display}"
    machine.succeed(
        scratch.as_user(
            f"Xvfb {scratch.display} -screen 0 1024x768x24 > {home}/xvfb.log 2>&1 &"
        ),
    )
    machine.wait_until_succeeds(
        scratch.as_user(f"{on_display} xdotool getdisplaygeometry"), timeout=WAIT
    )
    machine.succeed(
        # `DISPLAY`があるので、Qtのpinentryが選ばれます。
        scratch.as_user(
            f"({on_display} gpg-earendel export --homedir {scratch.gnupg_home}"
            f" --holder old --output {secret} {scratch.public_key} > {home}/qt.log 2>&1;"
            f" echo $? > {home}/qt.status) > /dev/null 2>&1 &"
        )
    )
    try:
        window = machine.wait_until_succeeds(
            scratch.as_user(
                f"{on_display} xdotool search --onlyvisible --class pinentry | grep ."
            ),
            timeout=WAIT,
        ).split()[0]
        machine.succeed(
            # ウィンドウマネージャが居ないので、入力の届く先を自分で合わせます。
            scratch.as_user(f"{on_display} xdotool windowfocus --sync {window}"),
            scratch.as_user(
                f"{on_display} xdotool type --delay 50 {shlex.quote(scratch.passphrase)}"
            ),
            scratch.as_user(f"{on_display} xdotool key Return"),
        )
        machine.wait_until_succeeds(f"test -e {home}/qt.status", timeout=WAIT)
    finally:
        # 失敗した時に、何が起きたかが分かるようにします。
        print(machine.succeed(f"cat {home}/qt.log {home}/xvfb.log"))
    assert machine.succeed(f"cat {home}/qt.status").strip() == "0", (
        "exportが失敗しました"
    )
    assert scratch.secret_subkeys(secret) == [encryption]
    scratch.agent_is_stopped()


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    user: str,
    passphrase: str,
    display: str,
) -> None:
    """本物のpinentryへキーを送って、副鍵の発行と秘密鍵の書き出しを確かめます。"""
    scratch = Scratch(machine, user, passphrase, display)

    machine.wait_for_unit("multi-user.target")

    with subtest("主鍵と暗号の副鍵のある鍵束を用意する"):
        encryption = prepare(scratch)

    with subtest("cursesのpinentryへtmuxから入力して、副鍵を発行する"):
        issue_with_curses(scratch, encryption)

    with subtest("DISPLAYが繋がらなければ、cursesのpinentryへ切り替える"):
        export_without_reachable_display(scratch, encryption)

    with subtest("Qtのpinentryへxdotoolから入力して、秘密鍵を書き出す"):
        export_with_qt(scratch, encryption)
