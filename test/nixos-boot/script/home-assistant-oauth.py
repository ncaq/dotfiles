from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    curl: str,
    server: str,
    host_name: str,
    container_address: str,
    port: int,
    url: str,
) -> None:
    machine.wait_for_unit("container@hass.service")
    systemctl = "systemctl --machine=hass"
    machine.succeed(f"{systemctl} stop home-assistant.service")
    machine.succeed(
        "systemd-run --machine=hass --quiet --collect --unit=home-assistant-oauth"
        " --uid=hass --gid=hass --property=RuntimeDirectory=home-assistant-oauth"
        f" -- {server}"
    )

    request = f"{curl} --fail --silent --max-time 5"
    path = "/.well-known/oauth-authorization-server"
    through_caddy = machine.wait_until_succeeds(
        f"{request} http://[::1]:{port}{path}", timeout=120
    )
    assert f'"authorization_endpoint":"{url}/' in through_caddy, through_caddy
    # ポートを書かなくても絶対URLになるなら、上の確認は何も見ていないことになります。
    direct = machine.succeed(
        f"{request} --header 'Host: {host_name}' http://[{container_address}]:{port}{path}"
    )
    assert '"authorization_endpoint":"/' in direct, direct

    # 後のトピックのために、元のHome Assistantに戻します。
    machine.succeed(
        f"{systemctl} stop home-assistant-oauth.service",
        f"{systemctl} start home-assistant.service",
    )
