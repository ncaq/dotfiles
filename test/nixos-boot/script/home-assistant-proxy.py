from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    curl: str,
    server: str,
    host_name: str,
    origin: str,
    url: str,
) -> None:
    """`origin`はcloudflaredが中継する先、`url`は端末が開くURLです。"""
    machine.wait_for_unit("container@hass.service")
    systemctl = "systemctl --machine=hass"
    unit = "home-assistant-proxy"
    machine.succeed(f"{systemctl} stop home-assistant.service")
    machine.succeed(
        f"systemd-run --machine=hass --quiet --collect --unit={unit}"
        f" --uid=hass --gid=hass --property=RuntimeDirectory={unit}"
        f" -- {server}"
    )

    # Cloudflareは、端末が送ってきた`X-Forwarded-For`を消さずに、端末のアドレスを後ろに足します。
    # 端末がローカルのアドレスを騙っている状態です。
    client = "2001:db8::1"
    request = (
        f"{curl} --silent --max-time 5 --header 'Host: {host_name}'"
        f" --header 'X-Forwarded-For: 192.168.0.1,{client}'"
        " --header 'X-Forwarded-Proto: https'"
    )
    metadata = machine.wait_until_succeeds(
        f"{request} --fail {origin}/.well-known/oauth-authorization-server",
        timeout=120,
    )
    assert f'"authorization_endpoint":"{url}/' in metadata, metadata

    # MCPのクライアントは、トークンの無い要求への応答からOAuthの入口を辿ります。
    headers = machine.succeed(
        f"{request} --output /dev/null --dump-header - {origin}/api/"
    )
    assert f'resource_metadata="{url}/' in headers, headers
    # 認証に失敗した記録に、Home Assistantが接続元と見なしたアドレスが残ります。
    machine.wait_until_succeeds(
        "systemd-run --machine=hass --pipe --wait --quiet --collect --"
        f" /run/current-system/sw/bin/journalctl --boot --unit={unit}"
        f" --grep='invalid authentication from .*[(]{client}[)]'",
        timeout=30,
    )

    # 後のトピックのために、元のHome Assistantに戻します。
    machine.succeed(
        f"{systemctl} stop {unit}.service",
        f"{systemctl} start home-assistant.service",
    )
