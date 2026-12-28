from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    curl: str,
    jq: str,
    login: str,
    add_other: str,
    new_admin: str,
    account: str,
    renamed_account: str,
    account_dir: str,
    auth_storage: str,
    origin: str,
    password: str,
) -> None:
    machine.wait_for_unit("container@hass.service")
    systemctl = "systemctl --machine=hass"
    run = "systemd-run --machine=hass --pipe --wait --quiet --collect"
    wait_ready = f"{curl} --fail --silent --max-time 5 {origin}/manifest.json"
    machine.wait_until_succeeds(wait_ready, timeout=120)

    # アカウントも利用者も無い状態で、認証無しで最初の管理者を作ろうとします。
    status = machine.succeed(
        f"{curl} --silent --max-time 10 --output /dev/null --write-out '%{{http_code}}'"
        f" --json @{new_admin} {origin}/api/onboarding/users"
    )
    assert status == "404", status
    machine.fail(f"{login} a a")

    install = "install --mode=0400 --owner=hass --group=hass"
    machine.succeed(
        f"{install} {account} {account_dir}/account.json",
        f"{systemctl} restart home-assistant.service",
    )
    machine.wait_until_succeeds(wait_ready, timeout=120)
    machine.fail(f"{login} declared wrong")
    machine.succeed(f"{login} declared '{password}'")
    # 状態のファイルへは少し遅れて書き込まれます。
    owners = (
        "[.data.users[] | select(.system_generated | not) | .name, .is_owner]"
        ' == ["declared", true]'
    )
    machine.wait_until_succeeds(
        f"{run} -- {jq} --exit-status '{owners}' {auth_storage}", timeout=30
    )

    # 画面で足したアカウントは、起動し直しても残ります。
    machine.succeed(
        f"{systemctl} stop home-assistant.service",
        f"{run} --uid=hass -- {add_other}",
        f"{systemctl} start home-assistant.service",
    )
    machine.wait_until_succeeds(wait_ready, timeout=120)
    machine.succeed(
        f"{login} declared '{password}'",
        f"{login} other '{password}'",
    )

    # 利用者が居る時に違うユーザ名を宣言しても、入口は増えません。
    # 増えると、ワンタイムパスワードの無い管理者が新しく作られます。
    machine.succeed(
        f"{install} {renamed_account} {account_dir}/account.json",
        f"{systemctl} restart home-assistant.service",
    )
    machine.wait_until_succeeds(wait_ready, timeout=120)
    machine.fail(f"{login} renamed '{password}'")
    machine.succeed(f"{login} declared '{password}'")
