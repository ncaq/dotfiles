# Home Assistantがcloudflaredからの要求を、端末から見たURLと接続元で扱うことと、
# 起動する前に書き込む設定が、画面で設定したものを消さないことを確認します(`network.nix`と`core-config.nix`)。
# URLを取り違えると、画面は開けるまま、MCPのクライアントのログインだけが壊れます。
# 接続元を取り違えると、インターネットからの接続がローカルからに見えます。
#
# cloudflaredはテストでは動かないので、付けるヘッダをテストが真似ます。
{
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config.local.homeAssistant) hostName;
  # 端末のアドレスです。
  clientAddress = "2001:db8::1";
in
container.runTest {
  name = "network";
  script = ./network.test.py;
  symbols = [
    "hass"
    "host"
  ];
  # Home Assistantは認証に失敗した接続元の名前を引いてから応答します。
  # 引けないと、要求のたびに時間切れまで待たされます。
  hassModule.networking.hosts.${clientAddress} = [ "client.example" ];
  args = {
    host_name = hostName;
    client_address = clientAddress;
    # 実際にcloudflaredが中継する先へ繋ぎます。
    origin = seminar.config.services.cloudflared.tunnels.seminar.ingress.${hostName};
    storage_dir = container.storageDir;
  };
}
