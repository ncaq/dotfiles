# Home Assistantがcloudflaredからの要求を、端末から見たURLと接続元で扱うことを確認します。
# URLを取り違えると、画面は開けるまま、MCPのクライアントのログインだけが壊れます。
# 接続元を取り違えると、インターネットからの接続がローカルからに見えます。
#
# どちらも画面での設定(`nixos/host/seminar/home-assistant/option.nix`)で決まり、
# テストVMのHome Assistantには入っていません。
# 動いているものを止めて、同じパッケージをその設定だけを入れて同じポートで起動します。
# cloudflaredは秘密情報が無くてテストVMでは動かないので、付けるヘッダをテストが真似ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  inherit (config.local.homeAssistant) hostName trustedProxy;
  url = "https://${hostName}";
  configuration = pkgs.writeText "home-assistant-proxy.yaml" (
    builtins.toJSON {
      homeassistant = {
        internal_url = url;
        external_url = url;
      };
      auth = { };
    }
  );
  # HTTPの設定はYAMLに書けないので、画面で設定した値を持つ状態のファイルを置きます。
  # 最初の版の形で書いて、今の版の形への変換はHome Assistantに任せます。
  httpStorage = pkgs.writeText "home-assistant-proxy-http.json" (
    builtins.toJSON {
      version = 1;
      minor_version = 1;
      key = "http";
      data = {
        use_x_forwarded_for = true;
        trusted_proxies = [ trustedProxy ];
      };
    }
  );
  server = pkgs.writeShellApplication {
    name = "home-assistant-proxy-server";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      cp ${configuration} "$RUNTIME_DIRECTORY/configuration.yaml"
      install -D --mode=0600 ${httpStorage} "$RUNTIME_DIRECTORY/.storage/http"
      exec ${hass.finalPackage}/bin/hass --config "$RUNTIME_DIRECTORY" --skip-pip
    '';
  };
in
if !(config.containers ? hass) then
  null
else
  {
    curl = lib.getExe pkgs.curl;
    server = lib.getExe server;
    host_name = hostName;
    # 実際にcloudflaredが中継する先へ繋ぎます。
    origin = config.services.cloudflared.tunnels.seminar.ingress.${hostName};
    inherit url;
  }
