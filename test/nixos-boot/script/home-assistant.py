from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    curl: str,
    ip: str,
    nc: str,
    nft: str,
    nsenter: str,
    config_dir: str,
    matter_state_dir: str,
    matter_uid: int,
    matter_gid: int,
    ping: str,
    container_address: str,
    host_address: str,
    ollama_url: str,
    port: int,
    matter_port: int,
    guest_lan_interface: str,
    lan_peer: str,
    radvd: str,
    rogue_router_config: str,
    thread_prefix: str,
    accepted_table: str,
    accepted_ruleset: str,
    probe_source_port: int,
    closed_udp_port: int,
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

    # コンテナの中から、Ollamaへ振り分けるホストのCaddyに届くことを見ます。
    # テストVMはtailnetに繋がらず振り分ける先が無いので、届けば502が返ります。
    # firewallが開いていないと、応答が無いまま時間切れになります。
    status = machine.succeed(
        f"{run} -- {curl} --silent --max-time 30 --output /dev/null"
        f" --write-out '%{{http_code}}' {ollama_url}/api/version"
    )
    assert status == "502", status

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

    # LANの機器と直に話すmatterjs-serverから、
    # 同じユーザのHome Assistantの認証情報を読めてはいけません。
    # 動いているプロセスの名前空間に、同じユーザとして入って見ます。
    systemctl = "/run/current-system/sw/bin/systemctl"
    matter_pid, hass_pid = (
        int(
            machine.succeed(
                f"{run} -- {systemctl} show --property=MainPID --value {unit}.service"
            )
        )
        for unit in ["matterjs-server", "home-assistant"]
    )
    as_matter = (
        f"{run} -- {nsenter} --target={matter_pid} --user --mount"
        f" --setuid={matter_uid} --setgid={matter_gid} --"
    )
    ls = "/run/current-system/sw/bin/ls"
    # 入り方が正しく、本来の権限では読めることの対照です。
    machine.succeed(f"{as_matter} {ls} {matter_state_dir}")
    machine.succeed(f"{run} --uid=hass -- {ls} {config_dir}/.storage")
    # Home Assistantのプロセスから見えるファイルを、`/proc`から辿ることもできません。
    for root in ["", f"/proc/{hass_pid}/root"]:
        machine.fail(f"{as_matter} {ls} {root}{config_dir}/.storage")
    # ホストのシステムバスにも繋がれません。
    # BlueZは誰からの命令も受け付けるので、繋がるとホストのBluetoothのアダプタを操作されます。
    # 同じ条件で繋がることは、上でHome Assistantとして確かめています。
    env = " ".join(f"{name}={value}" for name, value in dbus_environment.items())
    machine.fail(f"{as_matter} /run/current-system/sw/bin/env {env} {dbus_probe}")

    # LANのインタフェースの設定が失敗すると、
    # リンクローカルのアドレスだけは付いたまま、ルータの広告を受け取らなくなります。
    # テストVMにはルータが居ないので、設定が途中のままなのは正常です。
    link = machine.succeed(
        f"{run} -- /run/current-system/sw/bin/networkctl list --no-legend {guest_lan_interface}"
    )
    assert link.split()[-1] in {"configuring", "configured"}, link

    # Home Assistantは、起動した時に持っていたアドレスでだけmDNSを待ち受けます。
    # LANのアドレスより先に起動すると、動いたまま、LANの機器だけが見付からなくなります。
    # 他のトピックがHome Assistantを起動し直していることがあり、
    # その後の起動は必ずアドレスより後になるので、最初の記録を比べます。
    # `MESSAGE_ID`は、systemdがユニットを起動し終えた記録のものです。
    # どちらの時刻もマシンが起動してからのマイクロ秒です。
    address_ready, hass_started = (
        int(
            machine.succeed(
                f"{run} -- /run/current-system/sw/bin/journalctl --boot {match}"
                " --lines=+1 --output=json --output-fields=MESSAGE"
                """ | grep --only-matching '"__MONOTONIC_TIMESTAMP":"[0-9]*"'"""
                " | grep --only-matching '[0-9]*'"
            )
        )
        for match in [
            f"--unit=systemd-networkd --grep='^{guest_lan_interface}: Gained IPv6LL'",
            "--unit=home-assistant MESSAGE_ID=39f53479d3a045ac8e11786248231fbf",
        ]
    )
    assert address_ready < hass_started, f"{address_ready} >= {hass_started}"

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

    # 機器を見付けるmDNSは、逆にfirewallを通らないといけません。
    # 許可のルールが何にも一致しなくなると、Matterの機器だけが見付からなくなります。
    machine.succeed(f"{run} -- {nft} --file {accepted_ruleset}")
    list_counter = f"{run} -- {nft} list counter inet {accepted_table}"
    send_udp = f"echo probe | {nc} -u -w 1 -p {probe_source_port}"
    # 開けていないポートへ送ったものは数えられないことの対照です。
    machine.execute(f"{send_udp} {lan_address} {closed_udp_port}")
    # リンクローカルから送ると、マルチキャストも送信元で許可するルールの方に一致します。
    # 宛先で許可するルールを見るために、グローバルなアドレスから送ります。
    global_source = "2001:db8::1"
    machine.succeed(f"{ip} -6 address add {global_source}/64 dev {lan_peer} nodad")
    for counter, destination in {
        "mdns-unicast": lan_address,
        "mdns-multicast": f"-s {global_source} ff02::fb%{lan_peer}",
    }.items():
        # マルチキャストは、matterjs-serverがグループに参加するまでコンテナへ届きません。
        # 返事が無いと`nc`が失敗することがあるので、数だけを見ます。
        machine.wait_until_succeeds(
            f"{send_udp} {destination} 5353; {list_counter} {counter} | grep 'packets [1-9]'",
            timeout=60,
        )
    machine.succeed(f"{list_counter} closed-udp | grep 'packets 0 '")

    # Home Assistantへの接続はホストにだけ許しているので、
    # 自宅LANの機器がホストのアドレスを名乗っても受け入れてはいけません。
    # 応答は本物のホストへ返るので、繋がるかではなく受け入れたかを見ます。
    machine.execute(f"{nc} -s {host_address} -z -w 3 {lan_address} {port}")
    machine.succeed(f"{list_counter} spoofed-http-arrived | grep 'packets [1-9]'")
    machine.succeed(f"{list_counter} spoofed-http | grep 'packets 0 '")

    # 自宅LANの機器が流す偽のルータの広告で、経路を奪われてはいけません。
    # ホストとは平文のHTTPで話すので、奪われると応答がLANへ流れます。
    machine.succeed(
        f"systemd-run --unit=rogue-router {radvd} --nodaemon"
        f" --config={rogue_router_config} --pidfile=/run/rogue-router.pid"
    )
    # Threadのボーダールータが配るような経路は受け取ります。
    # 広告の最後に書いてあるので、これが入れば奪おうとする経路も処理し終わっています。
    machine.wait_until_succeeds(
        f"{run} -- {ip} -6 route show {thread_prefix} | grep 'dev {guest_lan_interface}'",
        timeout=60,
    )
    for destination in [host_address, "2001:db8:ffff::1"]:
        route = machine.succeed(f"{run} -- {ip} -6 route get {destination}")
        assert " dev eth0 " in route, route
    # 止める時に、配った経路を取り消す広告を流します。
    machine.succeed("systemctl stop rogue-router.service")
