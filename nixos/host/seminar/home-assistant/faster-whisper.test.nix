# 状態が空のHome Assistantが、画面から何も追加しなくてもfaster-whisperに繋がって、
# 音声アシスタントがそれを使うことを確認します(`faster-whisper.nix`)。
# 宣言した項目の形が上流の更新で合わなくなると、全ての統合が使えなくなります。
#
# 実機では別のコンテナで動く音声認識のサーバを、同じマシンの中で動かします。
# サーバ自身の振る舞いは`nixos/host/seminar/faster-whisper.test.nix`が見ます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config.local.fasterWhisper) hostName;
  whisper = seminar.config.containers.faster-whisper.config.services.wyoming.faster-whisper;
in
container.runTest {
  name = "faster-whisper";
  script = ./faster-whisper.test.py;
  symbols = [ "hass" ];
  hassModule = {
    networking.hosts = lib.mkForce { "::1" = [ hostName ]; };
    services.wyoming.faster-whisper = {
      inherit (whisper) package;
      servers.main = {
        enable = true;
        inherit (whisper.servers.main)
          language
          model
          sttLibrary
          uri
          ;
        zeroconf.enable = false;
        # テストのサンドボックスにはGPUが無く、CPUは`float16`に対応しません。
        device = "cpu";
        extraArgs = [
          "--compute-type"
          "int8"
        ];
      };
    };
  };
  args = {
    storage_dir = container.storageDir;
    host_name = hostName;
  };
}
