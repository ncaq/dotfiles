from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    ip: str,
    nc: str,
    nft: str,
    ping: str,
    socat: str,
    guest_lan_interface: str,
    lan_peer: str,
    lan_address: str,
    peer_address: str,
    ssdp_address: str,
    lan_broadcast: str,
    closed_ports: list[int],
    search_port: int,
    accepted_table: str,
    accepted_ruleset: str,
) -> None:
    """`lan_peer`は、コンテナのmacvlanと同じLANに居る機器の側のインタフェースです。"""
    machine.wait_for_unit("container@hass.service")
    run = "systemd-run --machine=hass --pipe --wait --quiet --collect"

    # 機器の側のアドレスは、同じ範囲を使う他のテストのために最後に消します。
    machine.succeed(f"{ip} address add {peer_address}/24 dev {lan_peer}")
    # LANの経路自体が通じていることの対照です。
    machine.wait_until_succeeds(f"{ping} -c 1 -W 2 {lan_address}")

    machine.succeed(f"{run} -- {nft} --file {accepted_ruleset}")
    list_counter = f"{run} -- {nft} list counter inet {accepted_table}"
    # 待ち受けが無くても接続は失敗するので、繋がるかではなくfirewallが受け入れたかを見ます。
    # Home Assistantはまだ起動の途中かもしれず、matterjs-serverは`::1`でしか待ち受けません。
    for port in closed_ports:
        machine.execute(f"{nc} -z -w 3 {lan_address} {port}")
        machine.succeed(f"{list_counter} arrived-{port} | grep 'packets [1-9]'")
        machine.succeed(f"{list_counter} accepted-{port} | grep 'packets 0 '")

    # 機器を見付けるためのmDNSと、機器が自分から流すSSDPの広告は、逆に受け入れます。
    # マルチキャストはグループに参加していないと届きません。
    # テストVMのHome AssistantはLANのインタフェースを選んでいないので、代わりに参加します。
    machine.succeed(
        "systemd-run --machine=hass --quiet --collect --unit=ssdp-member --"
        f" {socat} -u UDP4-RECV:1900,reuseaddr"
        f",ip-add-membership={ssdp_address}:{lan_address} STDOUT"
    )
    for name, destination in {
        "mdns": f"{lan_address}:5353",
        "ssdp-advertisement": f"{ssdp_address}:1900,ip-multicast-if={peer_address}",
    }.items():
        machine.wait_until_succeeds(
            f"echo probe | {socat} -u STDIN UDP4-DATAGRAM:{destination};"
            f" {list_counter} {name} | grep 'packets [1-9]'",
            timeout=30,
        )
    machine.succeed("systemctl --machine=hass stop ssdp-member.service")

    counter = f"{list_counter} ssdp-response"
    # 返事が無いと`nc`が失敗することがあるので、数だけを見ます。
    respond = f"echo probe | {nc} -u -w 1 {lan_address} {search_port}"
    # 探索を送る前は、同じポートへ送っても落とされます。
    machine.execute(respond)
    machine.succeed(f"{counter} | grep 'packets 0 '")
    # 探索を送ったポートは10秒だけ開くので、その間に返事を送ります。
    # Home Assistantと同じく、マルチキャストを出すインタフェースをアドレスで選びます。
    machine.wait_until_succeeds(
        f"echo probe | {run} -- {socat} -u STDIN UDP4-DATAGRAM:{ssdp_address}:1900"
        f",bind={lan_address}:{search_port},ip-multicast-if={lan_address};"
        f" {respond}; {counter} | grep 'packets [1-9]'",
        timeout=60,
    )

    # Wake-on-LANのブロードキャストも、ホストとのvethではなくLANへ出ます。
    route = machine.succeed(f"{run} -- {ip} -4 route get {lan_broadcast}")
    assert f" dev {guest_lan_interface} " in route, route

    machine.succeed(f"{ip} address del {peer_address}/24 dev {lan_peer}")
