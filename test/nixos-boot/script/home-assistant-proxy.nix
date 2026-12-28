# Home Assistantがcloudflaredからの要求を、端末から見たURLと接続元で扱うことを確認します
# (`nixos/host/seminar/home-assistant/network.nix`)。
# URLを取り違えると、画面は開けるまま、MCPのクライアントのログインだけが壊れます。
# 接続元を取り違えると、インターネットからの接続がローカルからに見えます。
#
# cloudflaredは秘密情報が無くてテストVMでは動かないので、付けるヘッダをテストが真似ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  inherit (config.local.homeAssistant) hostName;
  coreConfig = "${hass.configDir}/.storage/core.config";
  # 画面で自宅の標高と名前とURLを変えた後の状態にします。
  changeCoreConfig = pkgs.writeShellApplication {
    name = "home-assistant-change-core-config";
    runtimeInputs = with pkgs; [
      jq
      moreutils
    ];
    text = ''
      jq '.data += {elevation: 123, location_name: "changed", external_url: null}' ${coreConfig} |
        sponge ${coreConfig}
    '';
  };
  # 書き込みの途中で電源が落ちたような、壊れた状態にします。
  breakCoreConfig = pkgs.writeShellApplication {
    name = "home-assistant-break-core-config";
    text = ''
      printf '%s' "$1" >${coreConfig}
    '';
  };
in
if !(config.containers ? hass) then
  null
else
  {
    curl = lib.getExe pkgs.curl;
    jq = lib.getExe pkgs.jq;
    host_name = hostName;
    # 実際にcloudflaredが中継する先へ繋ぎます。
    origin = config.services.cloudflared.tunnels.seminar.ingress.${hostName};
    url = "https://${hostName}";
    http_storage = "${hass.configDir}/.storage/http";
    core_config = coreConfig;
    change_core_config = lib.getExe changeCoreConfig;
    break_core_config = lib.getExe breakCoreConfig;
  }
