# Home Assistantがcloudflaredからの要求を、端末から見たURLと接続元で扱うことと、
# 起動する前に書き込む設定が、画面で設定したものを消さないことを確認します(`network.nix`と`core-config.nix`)。
# URLを取り違えると、画面は開けるまま、MCPのクライアントのログインだけが壊れます。
# 接続元を取り違えると、インターネットからの接続がローカルからに見えます。
#
# cloudflaredはテストでは動かないので、付けるヘッダをテストが真似ます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix {
    inherit
      lib
      localLib
      testers
      seminar
      ;
  };
  inherit (seminar.config.local.homeAssistant) hostName;
in
container.runTest {
  name = "network";
  script = ./network.test.py;
  symbols = [
    "hass"
    "host"
  ];
  args = {
    host_name = hostName;
    # 実際にcloudflaredが中継する先へ繋ぎます。
    origin = seminar.config.services.cloudflared.tunnels.seminar.ingress.${hostName};
    storage_dir = "${container.hass.services.home-assistant.configDir}/.storage";
  };
}
