from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    curl: str,
    jq: str,
    host_name: str,
    origin: str,
    url: str,
    http_storage: str,
    core_config: str,
    change_core_config: str,
    break_core_config: str,
) -> None:
    """`origin`はcloudflaredが中継する先、`url`は端末が開くURLです。"""
    machine.wait_for_unit("container@hass.service")
    systemctl = "systemctl --machine=hass"
    run = "systemd-run --machine=hass --pipe --wait --quiet --collect"

    # Cloudflareは、端末が送ってきた`X-Forwarded-For`を消さずに、端末のアドレスを後ろに足します。
    # 端末がローカルのアドレスを騙っている状態です。
    client = "2001:db8::1"
    request = (
        f"{curl} --silent --max-time 5 --header 'Host: {host_name}'"
        f" --header 'X-Forwarded-For: 192.168.0.1,{client}'"
        " --header 'X-Forwarded-Proto: https'"
    )
    get_metadata = f"{request} --fail {origin}/.well-known/oauth-authorization-server"
    metadata = machine.wait_until_succeeds(get_metadata, timeout=120)
    assert f'"authorization_endpoint":"{url}/' in metadata, metadata

    # MCPのクライアントは、トークンの無い要求への応答からOAuthの入口を辿ります。
    headers = machine.succeed(
        f"{request} --output /dev/null --dump-header - {origin}/api/"
    )
    assert f'resource_metadata="{url}/' in headers, headers
    # 認証に失敗した記録に、Home Assistantが接続元と見なしたアドレスが残ります。
    machine.wait_until_succeeds(
        f"{run} -- /run/current-system/sw/bin/journalctl --boot --unit=home-assistant"
        f" --grep='invalid authentication from .*[(]{client}[)]'",
        timeout=30,
    )

    # 宣言したHTTPの設定は、Home Assistantが今の版の形に変換して書き戻します。
    # 形が合わないと、宣言は捨てられて既定の設定に戻ります。
    check = f"{run} -- {jq} --exit-status"
    machine.succeed(f"{check} .data.stable.use_x_forwarded_for {http_storage}")

    # 自宅の位置のように画面で設定したものを、起動の時に消してはいけません。
    # 宣言した項目は、画面で変えても元に戻ります。
    machine.succeed(
        f"{systemctl} stop home-assistant.service",
        f"{run} --uid=hass -- {change_core_config}",
        f"{systemctl} start home-assistant.service",
    )
    machine.wait_until_succeeds(get_metadata, timeout=120)
    machine.succeed(
        f"{check} '.data.elevation == 123' {core_config}",
        f"""{check} '.data.location_name == "自宅"' {core_config}""",
        f"""{check} '.data.external_url == "{url}"' {core_config}""",
    )

    # ファイルが壊れていても、宣言した項目だけで起動します。
    # 作り直したファイルの形の変換で、宣言した言語が英語に戻ってもいけません。
    for broken in ["{", ""]:
        machine.succeed(
            f"{systemctl} stop home-assistant.service",
            f"{run} --uid=hass -- {break_core_config} '{broken}'",
            f"{systemctl} start home-assistant.service",
        )
        metadata = machine.wait_until_succeeds(get_metadata, timeout=120)
        assert f'"authorization_endpoint":"{url}/' in metadata, metadata
        machine.succeed(f"""{check} '.data.language == "ja"' {core_config}""")
