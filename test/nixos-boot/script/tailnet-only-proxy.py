import ipaddress
from typing import TypedDict

from test_driver.machine import BaseMachine

# 届かない時に待つ秒数です。
# 落とされた接続は応答が無いので、この秒数で諦めた時に繋がらなかったと判定します。
TIMEOUT_SECONDS = 3


class Target(TypedDict):
    socket: str
    port: str


def test(
    machine: BaseMachine,
    ip: str,
    nc: str,
    lan_interface: str,
    lan_ipv4_subnet: str,
    tailscale_interface: str,
    tailscale_ipv4_range: str,
    tailscale_ipv6_range: str,
    lan_allowed_port: str,
    targets: list[Target],
) -> None:
    """`targets`は、全てのアドレスで待ち受けてコンテナへ中継するsocketとTCPのポートです。"""
    # LANのグローバルIPv6の代わりに、ドキュメント用のアドレスを使います。
    lan_ipv6_subnet = "2001:db8:10::/64"
    # LANのリンクローカルIPv6です。
    # 自動で付くアドレスは決まった値にならず、DADも待つので、決まったアドレスを足します。
    lan_link_local = "fe80::/64"
    machine.wait_for_unit("nftables.service")

    # テストVMにはLANのインタフェースも`tailscale0`も無いので、
    # VM本体の側の端に同じ名前を付けたvethで、それぞれの送信元をnetnsに作ります。
    # VM本体には各ネットワークの1番目のアドレスを、netnsには2番目のアドレスを付けます。
    # 送信元のアドレスはnetnsの側にだけあるので、VM本体の中で短絡しません。
    links = [
        ("lan", lan_interface, [lan_ipv4_subnet, lan_ipv6_subnet, lan_link_local]),
        ("tailnet", tailscale_interface, [tailscale_ipv4_range, tailscale_ipv6_range]),
    ]
    for netns, interface, networks in links:
        machine.succeed(
            f"{ip} netns add {netns}",
            f"{ip} link add {interface} type veth peer name peer netns {netns}",
            f"{ip} link set {interface} up",
            f"{ip} -n {netns} link set peer up",
        )
        for network in map(ipaddress.ip_network, networks):
            # IPv6はDADを待たずに使えるようにします。
            nodad = "nodad" if network.version == 6 else ""
            machine.succeed(
                f"{ip} addr add {network[1]}/{network.prefixlen} dev {interface} {nodad}",
                f"{ip} -n {netns} addr add {network[2]}/{network.prefixlen} dev peer {nodad}",
            )

    def destination(network: str) -> str:
        """`network`のVM本体の側のアドレスです。"""
        address = ipaddress.ip_network(network)[1]
        # リンクローカルのアドレスには、どのインタフェースから出すかを付けます。
        return f"{address}%peer" if address.is_link_local else str(address)

    def connect(netns: str, network: str, port: str) -> str:
        return f"{ip} netns exec {netns} {nc} -z -w {TIMEOUT_SECONDS} {destination(network)} {port}"

    # LANからの経路自体が通じていることを、LANから許可しているsshで確かめます。
    # これが繋がらないと、下の繋がらないことの確認は何も見ていないことになります。
    # sshはLANのIPv6をリンクローカルからだけ許可しているので、IPv6の対照はリンクローカルで取ります。
    # グローバルIPv6は同じvethの同じ経路を通るので、リンクローカルで通じていれば通じています。
    for network in [lan_ipv4_subnet, lan_link_local]:
        machine.succeed(connect("lan", network, lan_allowed_port))

    # 転送先のコンテナは秘密情報を要してテストVMでは起動しないので、
    # 繋がると中継のserviceの起動が失敗して、socketも待ち受けをやめます。
    # 確かめる前ごとにsocketを起動し直して、待ち受けている状態で繋ぎます。
    def listen(socket: str) -> None:
        machine.succeed(
            f"systemctl reset-failed {socket}", f"systemctl restart {socket}"
        )

    for target in targets:
        socket, port = target["socket"], target["port"]
        listen(socket)
        for network in [lan_ipv4_subnet, lan_ipv6_subnet, lan_link_local]:
            machine.fail(connect("lan", network, port))
        for network in [tailscale_ipv4_range, tailscale_ipv6_range]:
            listen(socket)
            machine.succeed(connect("tailnet", network, port))
