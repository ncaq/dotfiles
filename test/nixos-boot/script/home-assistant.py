from urllib.parse import urlsplit

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    address: str,
    port: int,
    guest_lan_interface: str,
    nc: str,
    ollama_url: str,
    dbus_probe: str,
    dbus_environment: dict[str, str],
) -> None:
    machine.wait_for_unit("container@hass.service")
    # 中のコマンドを、ホストから中のsystemdに頼んで動かします。
    run = "systemd-run --machine=hass --pipe --wait --quiet --collect"

    # ホストからvethを通って、残すディレクトリを使って動いているHome Assistantへ届くことを見ます。
    machine.wait_for_open_port(port, address)

    # コンテナの中から、Ollamaへ振り分けるホストのCaddyに届くことを見ます。
    # 名前とCaddyの待ち受けとホストのfirewallのどれが欠けても、繋がりません。
    ollama = urlsplit(ollama_url)
    machine.succeed(f"{run} -- {nc} -z -w 5 {ollama.hostname} {ollama.port}")

    # UIDのずれたコンテナの中から、ホストのシステムバスの認証を通れることを見ます。
    # 通れないと、Home Assistantは動いたまま、Bluetoothのアダプタだけが見付かりません。
    setenv = " ".join(
        f"--setenv={name}={value}" for name, value in dbus_environment.items()
    )
    machine.succeed(f"{run} --uid=hass {setenv} -- {dbus_probe}")

    # nspawnが渡すmacvlanの名前が、コンテナの中の設定と揃っていることを見ます。
    # 食い違うと、LANの機器だけが見付からなくなります。
    link = machine.succeed(
        f"{run} -- /run/current-system/sw/bin/networkctl list --no-legend {guest_lan_interface}"
    )
    assert link.split()[-1] == "configured", link
