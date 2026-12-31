import json
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from nspawn_network import can_connect, network_of, send_udp
from test_driver.machine import NspawnMachine

# systemdがユニットを起動し終えた記録の`MESSAGE_ID`です。
UNIT_STARTED = "39f53479d3a045ac8e11786248231fbf"


def wait_for_output(machine: NspawnMachine, command: str, expected: str) -> None:
    """`command`の出力に`expected`が現れるまで待ちます。"""
    deadline = time.monotonic() + 60
    while expected not in (output := machine.succeed(command)):
        assert time.monotonic() < deadline, (command, output)
        time.sleep(1)


def check_isolation(
    hass: NspawnMachine, matter_state_dir: str, secret_dirs: list[str]
) -> None:
    """matterjs-serverから、同じユーザのHome Assistantの認証情報を読めてはいけません。

    matterjs-serverはLANの機器と直に話すので、乗っ取られた時のために分けてあります。
    動いているプロセスの名前空間に、同じユーザとして入って見ます。
    """
    matter = hass.get_unit_info("matterjs-server.service")
    hass_pid = hass.get_unit_property("home-assistant.service", "MainPID")
    as_matter = (
        f"nsenter --target={matter['MainPID']} --user --mount"
        f" --setuid={matter['UID']} --setgid={matter['GID']} --"
    )
    # 入り方が正しく、本来の権限では読めることの対照です。
    hass.succeed(f"{as_matter} ls {matter_state_dir}")
    for secret_dir in secret_dirs:
        hass.succeed(f"setpriv --reuid=hass --regid=hass --init-groups ls {secret_dir}")
    # Home Assistantのプロセスから見えるファイルを、`/proc`から辿ることもできません。
    for root in ["", f"/proc/{hass_pid}/root"]:
        for secret_dir in secret_dirs:
            hass.fail(f"{as_matter} ls {root}{secret_dir}")


def check_startup_order(hass: NspawnMachine, guest_lan_interface: str) -> None:
    """Home Assistantとmatterjs-serverは、LANのアドレスが付いてから起動します。

    Home Assistantは、起動した時に持っていたアドレスでだけmDNSを待ち受けます。
    LANのアドレスより先に起動すると、動いたまま、LANの機器だけが見付からなくなります。
    matterjs-serverも、先に起動すると機器への最初の接続に失敗します。
    """

    def first_recorded_at(match: str) -> int:
        """最初の記録の、マシンが起動してからのマイクロ秒です。"""
        entry = hass.succeed(f"journalctl --boot --output=json --lines=+1 {match}")
        return int(json.loads(entry)["__MONOTONIC_TIMESTAMP"])

    address_ready = first_recorded_at(
        f"--unit=systemd-networkd --grep='^{guest_lan_interface}: Gained IPv6LL'"
    )
    for unit in ["home-assistant", "matterjs-server"]:
        started = first_recorded_at(f"--unit={unit} MESSAGE_ID={UNIT_STARTED}")
        assert address_ready < started, (unit, address_ready, started)


def test(
    hass: NspawnMachine,
    lan: NspawnMachine,
    secret_dirs: list[str],
    matter_state_dir: str,
    host_address: str,
    port: int,
    matter_port: int,
    guest_lan_interface: str,
    peer_interface: str,
    thread_prefix: str,
    probe_source_port: int,
    closed_udp_port: int,
) -> None:
    """`peer_interface`は、`lan`のマシンの、自宅LANに居るインタフェースです。"""
    lan.start()
    hass.start()

    hass.wait_for_unit("home-assistant.service")
    hass.wait_for_open_port(matter_port, "::1")
    # 購読の通知を落とさないための値が、コンテナの中で実際に効いていることを見ます。
    # コンテナの中のsysctlは、書き込めない項目があってもエラーにならずに飛ばされます。
    # `/proc/sys/net`には、読んだプロセスのネットワーク名前空間の値が見えます。
    with network_of(hass):
        for name in ["nf_conntrack_udp_timeout", "nf_conntrack_udp_timeout_stream"]:
            timeout = Path("/proc/sys/net/netfilter", name).read_text()
            assert int(timeout) == 3700, f"{name}: {timeout}"

    check_isolation(hass, matter_state_dir, secret_dirs)
    check_startup_order(hass, guest_lan_interface)

    # LANのインタフェースの設定が失敗すると、
    # リンクローカルのアドレスだけは付いたまま、ルータの広告を受け取らなくなります。
    # 固定のIPv4アドレスがあるので、ルータが居なくても設定は終わります。
    link = hass.succeed(f"networkctl list --no-legend {guest_lan_interface}")
    assert link.split()[-1] == "configured", link

    # リンクローカルから送ると、マルチキャストも送信元で許可するルールの方に一致します。
    # 宛先で許可するルールを見るために、グローバルなアドレスからも送ります。
    global_source = "2001:db8::1"
    for address in [f"{global_source}/64", f"{host_address}/128"]:
        lan.succeed(f"ip -6 address add {address} dev {peer_interface} nodad")
    # `<名前> <状態> <アドレス>/<プレフィックス長>`の形の1行です。
    link_local = hass.succeed(
        f"ip -6 -brief addr show dev {guest_lan_interface} scope link"
    ).split()[2]
    lan_address = f"{link_local.split('/')[0]}%{peer_interface}"
    # LANの経路自体が通じていることの対照です。
    lan.wait_until_succeeds(f"ping -c 1 -W 2 {lan_address}")
    # マルチキャストは、matterjs-serverがグループに参加するまで届きません。
    # ポートの待ち受けと参加のどちらが先かは、上流の作り次第です。
    wait_for_output(hass, f"ip maddress show dev {guest_lan_interface}", "ff02::fb")

    with network_of(lan):
        # 時間切れを待つので同時に繋ぎます。作ったスレッドも同じ名前空間に入ります。
        with ThreadPoolExecutor() as pool:
            attempts = {
                (closed_port, source): pool.submit(
                    can_connect, lan_address, closed_port, source
                )
                for closed_port, source in [
                    # macvlanの通信はホストのfirewallを通らないので、
                    # コンテナの中のfirewallだけが、自宅LANからの接続を止めます。
                    (port, None),
                    (matter_port, None),
                    # Home Assistantへの接続はホストにだけ許しているので、
                    # 自宅LANの機器がホストのアドレスを名乗っても受け入れてはいけません。
                    # 応答は本物のホストへ返るので、どちらにしても繋がりません。
                    # 受け入れたかは、下でコンテナの側から見ます。
                    (port, host_address),
                ]
            }
        for attempt, connected in attempts.items():
            assert not connected.result(), attempt

        # 機器を見付けるmDNSは、逆にfirewallを通らないといけません。
        # 許可のルールが何にも一致しなくなると、Matterの機器だけが見付からなくなります。
        # 開けていないポートへ送ったものは、数えられないことの対照です。
        for destination, destination_port, source in [
            (lan_address, 5353, "::"),
            (f"ff02::fb%{peer_interface}", 5353, global_source),
            (lan_address, closed_udp_port, "::"),
        ]:
            sent = send_udp(destination, destination_port, (source, probe_source_port))
            assert sent == "sent", (destination, destination_port, sent)

    for counter, is_counted in {
        "mdns-unicast": True,
        "mdns-multicast": True,
        "closed-udp": False,
        "spoofed-http-arrived": True,
        "spoofed-http": False,
    }.items():
        listed = hass.succeed(f"nft list counter inet accepted {counter}")
        assert ("packets 0 " not in listed) == is_counted, listed

    # 自宅LANの機器が流す偽のルータの広告で、経路を奪われてはいけません。
    # ホストとは平文のHTTPで話すので、奪われると応答がLANへ流れます。
    lan.succeed("systemctl start radvd.service")
    # Threadのボーダールータが配るような経路は受け取ります。
    # 広告の最後に書いてあるので、これが入れば奪おうとする経路も処理し終わっています。
    wait_for_output(
        hass, f"ip -6 route show {thread_prefix}", f"dev {guest_lan_interface}"
    )
    for destination in [host_address, "2001:db8:ffff::1"]:
        route = hass.succeed(f"ip -6 route get {destination}")
        assert " dev eth0 " in route, route
