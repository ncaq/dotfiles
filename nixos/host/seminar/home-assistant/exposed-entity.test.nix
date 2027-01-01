# 音声アシスタントに見せるエンティティが、画面で変えても、
# 次の起動で規則の通りへ戻ることを確認します(`exposed-entity.nix`)。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config.local.homeAssistant) hiddenEntities unexposedEntities;
  # 画面から追加する統合はテストに無いので、できるのはリポジトリで宣言したエンティティだけです。
  declared = map (entity: entity.default_entity_id) (
    lib.concatMap (
      block: lib.concatLists (lib.attrValues block)
    ) container.hass.services.home-assistant.config.template
  );
in
container.runTest {
  name = "exposed-entity";
  script = ./exposed-entity.test.py;
  symbols = [ "hass" ];
  args = {
    storage_dir = container.storageDir;
    inherit declared;
    hidden = lib.head hiddenEntities;
    unexposed = lib.head unexposedEntities;
  };
}
