from test_driver.machine import BaseMachine


def test(machine: BaseMachine, probe: str) -> None:
    machine.succeed(probe)
