# 状態が空のHome Assistantが、画面から何も追加しなくてもIrodori-TTSで読み上げられて、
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
  inherit (seminar.config.local) irodori homeAssistant;
  server = seminar.config.containers.irodori.config.systemd.services.irodori;
  username = "declared";
in
container.runTest {
  name = "irodori";
  script = ./irodori.test.py;
  symbols = [
    "hass"
    "host"
  ];
  hassModule = {
    networking.hosts = lib.mkForce { "::1" = [ irodori.hostName ]; };
    systemd = {
      services.irodori = {
        inherit (server) after serviceConfig wantedBy;
      };
      # 読み上げのAPIを使うのにログインが要ります。
      tmpfiles.rules = [
        "C ${container.accountFile} 0400 hass hass - ${container.account username}"
      ];
    };
  };
  args = {
    storage_dir = container.storageDir;
    origin = "http://[${container.address.guest6}]:${toString homeAssistant.port}";
    address = container.address.guest6;
    inherit (homeAssistant) port;
    irodori_port = irodori.port;
    client_id = container.clientId;
    inherit username;
    inherit (container) password;
  };
}
