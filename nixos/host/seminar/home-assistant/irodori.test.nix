# 状態が空のHome Assistantが、画面から何も追加しなくてもIrodori-TTSを読み上げに使えて、
# 音声アシスタントがそれを使うことを確認します(`irodori.nix`)。
# 宣言した項目の形が上流の更新で合わなくなると、全ての統合が使えなくなります。
#
# 実機では別のコンテナで動く読み上げのサーバを、同じマシンの中で動かします。
# サーバ自身の振る舞いは`nixos/host/seminar/irodori.test.nix`が見ます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config.local.irodori) hostName port;
  server = seminar.config.containers.irodori.config.systemd.services.irodori;
in
container.runTest {
  name = "irodori";
  script = ./irodori.test.py;
  symbols = [ "hass" ];
  hassModule = {
    networking.hosts = lib.mkForce { "::1" = [ hostName ]; };
    systemd.services.irodori = {
      inherit (server) after serviceConfig wantedBy;
    };
  };
  args = {
    storage_dir = container.storageDir;
    inherit port;
  };
}
