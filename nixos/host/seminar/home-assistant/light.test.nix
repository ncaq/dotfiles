# 赤外線の照明のライトのエンティティ(`light.nix`)が、
# 実機と同じ版のHome Assistantの中で、元のスイッチの状態を映して操作を送ることを確認します。
{
  lib,
  runCommand,
  seminar,
}:
let
  probe = import ./test/probe.nix { inherit lib runCommand seminar; };
  inherit (probe.hass.config) template;
  lights = lib.concatMap (block: block.light or [ ]) template;
in
assert lib.assertMsg (lights != [ ]) "赤外線の照明のエンティティがありません";
probe.check {
  name = "light";
  component = "light";
  arguments = {
    inherit template;
    sources = lib.listToAttrs (
      map (
        light: lib.nameValuePair light.default_entity_id (lib.head light.turn_on).target.entity_id
      ) lights
    );
  };
  # Home Assistantは、状態の式がおかしくてもエラーをログに書くだけで動き続けます。
  # 元のスイッチが利用不可の間に操作した時の警告は、テストの場面によるものなので見ません。
  rejectErrorLog = true;
}
