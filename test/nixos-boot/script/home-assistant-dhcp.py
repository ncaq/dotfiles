from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    ip: str,
    lan_peer: str,
    gateway_address: str,
    dnsmasq: str,
    ptr_address: str,
    ptr_hostname: str,
    dhcp_request: str,
    dhcp_address: str,
    dhcp_hostname: str,
) -> None:
    """`lan_peer`は、コンテナのmacvlanと同じLANに居るルータと機器の側のインタフェースです。"""
    machine.wait_for_unit("container@hass.service")
    run = "systemd-run --machine=hass --pipe --wait --quiet --collect"

    def discovered(address: str, hostname: str) -> str:
        return (
            f"{run} -- /run/current-system/sw/bin/journalctl --boot --unit=home-assistant"
            f" --grep='Processing updated address data for {address}: .* hostname={hostname}$'"
        )

    # 機器の側のアドレスは、同じ範囲を使う他のテストのために最後に消します。
    peer_addresses = [gateway_address, ptr_address]
    for address in peer_addresses:
        machine.succeed(f"{ip} address add {address}/24 dev {lan_peer}")
    machine.succeed(f"systemd-run --unit=lan-router-dns {dnsmasq}")

    # ARPとPTRで探すのは、起動し終えた時と、その後の1時間ごとです。
    machine.succeed("systemctl --machine=hass restart home-assistant.service")
    machine.wait_until_succeeds(discovered(ptr_address, ptr_hostname), timeout=180)

    # 監視が始まる前に流れたものは拾えないので、見付かるまで送り直します。
    machine.wait_until_succeeds(
        f"{dhcp_request} {lan_peer} {ptr_address} {dhcp_address} {dhcp_hostname};"
        f" {discovered(dhcp_address, dhcp_hostname)}",
        timeout=60,
    )

    machine.succeed("systemctl stop lan-router-dns.service")
    for address in peer_addresses:
        machine.succeed(f"{ip} address del {address}/24 dev {lan_peer}")
