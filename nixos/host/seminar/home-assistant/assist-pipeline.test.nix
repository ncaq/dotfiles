# 状態が空のHome Assistantが、宣言した音声アシスタントを読み込めることと、
# 画面で変えた音声アシスタントとClaudeの会話エージェントが、次の起動で宣言へ戻ることを確認します
# (`assist-pipeline.nix`と`anthropic.nix`)。
{
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config.local.homeAssistant) assistPipeline port;
in
container.runTest {
  name = "assist-pipeline";
  script = ./assist-pipeline.test.py;
  symbols = [ "hass" ];
  args = {
    storage_dir = container.storageDir;
    inherit port;
    declared = assistPipeline;
  };
}
