# Home AssistantがOAuthの入口を、端末から繋がる絶対URLで答えることを確認します。
# 中継のCaddyが`Host`に書くポート(`nixos/host/seminar/home-assistant/tailscale-serve.nix`)が無くなっても、
# 画面は開けるまま、MCPのクライアントのログインだけが壊れます。
#
# 自宅ネットワークのURLは画面で設定するもので、テストVMのHome Assistantには入っていません。
# 動いているものを止めて、同じパッケージをURLだけを設定して同じポートで起動します。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  inherit (config.local.homeAssistant) port url;
  configuration = pkgs.writeText "home-assistant-oauth.yaml" (
    builtins.toJSON {
      homeassistant.internal_url = url;
      auth = { };
    }
  );
  server = pkgs.writeShellApplication {
    name = "home-assistant-oauth-server";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      cp ${configuration} "$RUNTIME_DIRECTORY/configuration.yaml"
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
    host_name = lib.removePrefix "https://" url;
    container_address = config.machineAddresses.hass.guest6;
    inherit port url;
  }
