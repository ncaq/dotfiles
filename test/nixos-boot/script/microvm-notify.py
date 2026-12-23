import datetime

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    notify_sockets: dict[str, str],
    notify_while_frozen: str,
    kill_relay: str,
    send_notify: str,
    probe_errno: str,
    restart_errno: str,
) -> None:
    """`notify_sockets`は、microVMの名前から、通知を受けるホスト側のソケットへの対応です。
    `notify_while_frozen`は、PID 1を凍結している間に通知を1つ送るコマンドです。
    `kill_relay`は、ホストのsystemdへ通知を送っている常駐のsocatを止めるコマンドです。
    `send_notify`は、ソケットへ通知を1つ送るコマンドです。
    `probe_errno`と`restart_errno`は、届いたことを見分けるために送る値です。
    """

    def status_errno_is(unit: str, expected: str) -> str:
        return f'test "$(systemctl show {unit} --property=StatusErrno --value)" = {expected}'

    for name, socket in notify_sockets.items():
        unit = f"microvm@{name}.service"
        machine.wait_for_unit(unit)
        machine.succeed(f"{notify_while_frozen} {unit} {socket} ERRNO={probe_errno}")
        machine.wait_until_succeeds(
            status_errno_is(unit, probe_errno),
            timeout=datetime.timedelta(seconds=60),
        )
        # ホストのsystemdへ通知を送っている常駐のsocatを止めても、
        # その後の通知が届くことを見ます。
        # 止めた直後の通知は失われて構わないので、届くまで送り直します。
        machine.succeed(f"{kill_relay} {unit}")
        machine.wait_until_succeeds(
            f"{send_notify} {socket} ERRNO={restart_errno}"
            f" && {status_errno_is(unit, restart_errno)}",
            timeout=datetime.timedelta(seconds=60),
        )
