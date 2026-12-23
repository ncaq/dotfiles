# LoRA ManagerがCivitaiからモデルとメタデータを取得するための認証設定。
{
  config,
  ...
}:
{
  containers.comfyui = {
    # 渡し方は`nixos/README.md`の「コンテナとmicroVM」に書いている。
    extraFlags = [ "--load-credential=civitai-env:${config.sops.templates."civitai-env".path}" ];
    config.systemd.services.comfyui.serviceConfig.EnvironmentFile =
      "/run/credentials/@system/civitai-env";
  };
  sops = {
    templates."civitai-env" = {
      content = ''
        CIVITAI_API_KEY=${config.sops.placeholder."civitai-api-key"}
      '';
      restartUnits = [ "container@comfyui.service" ];
    };
    # placeholder参照のための宣言。
    # `/run/secrets`に展開されるファイル自体はどこからも参照しない。
    secrets."civitai-api-key" = {
      sopsFile = ../../../../secrets/civitai.yaml;
      key = "api_key";
    };
  };
}
