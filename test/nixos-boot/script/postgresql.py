from test_driver.machine import BaseMachine


def test(machine: BaseMachine) -> None:
    machine.wait_for_unit("postgresql-ready.service")
