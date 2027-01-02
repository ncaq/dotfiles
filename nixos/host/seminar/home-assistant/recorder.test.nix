# Home Assistantが状態の履歴をPostgreSQLへ書き込むことを確認します(`recorder.nix`)。
#
# ドライバが無くても接続先を書き間違えても、評価とビルドは通り、
# Home Assistantも履歴を残さないまま動き続けます。
{
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config) serviceUser;
in
container.runTest {
  name = "recorder";
  script = ./recorder.test.py;
  symbols = [ "hass" ];
  args.owner = { inherit (serviceUser.hass) uid gid; };
}
