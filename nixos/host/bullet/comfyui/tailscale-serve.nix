# bulletの電源が入っている時に他の端末からもComfyUIを使えるように、
# Tailscale Serveでtailnet内に公開する。
# LoRA Managerは`/loras_static`などのルート絶対URLを使うため、
# サブパスではなく専用のTailscale Serviceのルートへ公開する。
{ lib, config, ... }:
let
  service = "svc:comfyui";
in
{
  local.tailscaleServe.services.comfyui = {
    inherit service;
    label = "ComfyUI";
    port = config.containers.comfyui.config.services.comfyui.port;
    socket = "comfyui-proxy.socket";
  };
  # LoRA Managerは、DNSリバインディングへの対策として、
  # localhostとIPアドレス以外の`Host`で来たAPIへのリクエストを403で拒否する。
  # Tailscale Serveは`Host`をそのまま渡すので、公開している名前だけを許可する。
  containers.comfyui.config.systemd.services.comfyui.environment.LORA_MANAGER_ALLOWED_HOSTS =
    "${lib.removePrefix "svc:" service}.${config.local.tailscale.tailnet}";
}
