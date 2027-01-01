# 状態が空のHome AssistantにGoogle翻訳の日本語の読み上げができることと、
# 他の言語の項目がエンティティごと消えることを確認します(`google-translate.nix`)。
{
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
in
container.runTest {
  name = "google-translate";
  script = ./google-translate.test.py;
  symbols = [ "hass" ];
  args.storage_dir = container.storageDir;
}
