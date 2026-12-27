from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    curl: str,
    ip: str,
    nc: str,
    ping: str,
    container_address: str,
    port: int,
    matter_port: int,
    guest_lan_interface: str,
    lan_peer: str,
    dbus_probe: str,
    dbus_environment: dict[str, str],
) -> None:
    """`lan_peer`は、コンテナのmacvlanと同じLANに居る機器の側のインタフェースです。"""
    machine.wait_for_unit("container@hass.service")
    # 中のコマンドを、ホストから中のsystemdに頼んで動かします。
    run = "systemd-run --machine=hass --pipe --wait --quiet --collect"

    # Tailscale Serveは`X-Forwarded-For`を付けて転送してきます。
    # Caddyが取り除かないと、Home Assistantは全ての要求を400で拒否します。
    request = f"{curl} --silent --max-time 5 --header 'X-Forwarded-For: 2001:db8::1'"
    machine.wait_until_succeeds(f"{request} --fail http://[::1]:{port}/manifest.json")
    # 取り除く必要が無くなっていたら、上の確認は何も見ていないことになります。
    status = machine.succeed(
        f"{request} --output /dev/null --write-out '%{{http_code}}'"
        f" http://[{container_address}]:{port}/manifest.json"
    )
    assert status == "400", status

    # UIDのずれたコンテナの中から、ホストのシステムバスの認証を通れることを見ます。
    # 通れないと、Home Assistantは動いたまま、Bluetoothのアダプタだけが見付かりません。
    setenv = " ".join(
        f"--setenv={name}={value}" for name, value in dbus_environment.items()
    )
    machine.succeed(f"{run} --uid=hass {setenv} -- {dbus_probe}")

    machine.wait_until_succeeds(
        f"{run} -- {curl} --fail --silent --max-time 5 http://[::1]:{matter_port}/health"
    )
    # 購読の通知を落とさないための値が、コンテナの中で実際に効いていることを見ます。
    # コンテナの中のsysctlは、書き込めない項目があってもエラーにならずに飛ばされます。
    cat = "/run/current-system/sw/bin/cat"
    for name in ["nf_conntrack_udp_timeout", "nf_conntrack_udp_timeout_stream"]:
        timeout = machine.succeed(f"{run} -- {cat} /proc/sys/net/netfilter/{name}")
        assert int(timeout) == 3700, f"{name}: {timeout}"

    # LANのインタフェースの設定が失敗すると、
    # リンクローカルのアドレスだけは付いたまま、ルータの広告を受け取らなくなります。
    # テストVMにはルータが居ないので、設定が途中のままなのは正常です。
    link = machine.succeed(
        f"{run} -- /run/current-system/sw/bin/networkctl list --no-legend {guest_lan_interface}"
    )
    assert link.split()[-1] in {"configuring", "configured"}, link

    # macvlanの通信はホストのfirewallを通らないので、
    # コンテナの中のfirewallだけが、自宅LANからHome Assistantへの接続を止めます。
    # `<名前> <状態> <アドレス>/<プレフィックス長>`の形の1行です。
    link_local = machine.succeed(
        f"{run} -- {ip} -6 -brief addr show dev {guest_lan_interface} scope link"
    ).split()[2]
    lan_address = f"{link_local.split('/')[0]}%{lan_peer}"
    # LANの経路自体が通じていることの対照です。
    machine.wait_until_succeeds(f"{ping} -c 1 -W 2 {lan_address}")
    for closed_port in [port, matter_port]:
        machine.fail(f"{nc} -z -w 3 {lan_address} {closed_port}")
