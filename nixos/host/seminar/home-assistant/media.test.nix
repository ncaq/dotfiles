# Home Assistantが`media_dirs`を受け入れて起動し、
# メディアをログイン無しでは見せないことを確認します(`media.nix`)。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
in
container.runTest {
  name = "media";
  script = ./media.test.py;
  symbols = [
    "hass"
    "host"
  ];
  args = {
    media_keys = lib.attrNames container.hass.services.home-assistant.config.homeassistant.media_dirs;
    address = container.address.guest6;
    inherit (seminar.config.local.homeAssistant) port;
  };
}
