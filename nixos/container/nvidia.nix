/**
  NVIDIAのGPUで計算するコンテナへ、推論に必要な最小限のデバイスとドライバを渡す。

  ```nix
  containers.ollama.local.nvidia = true;
  ```
*/
{ lib, config, ... }:
let
  # NVIDIAのcharデバイスはioctl経由の攻撃面が広いので、
  # モード設定用の`nvidia-modeset`とデバッグ用の`nvidia-uvm-tools`は渡さない。
  #
  # デバイスノードは0666、ドライバのライブラリはworld-readableなので、
  # UIDがマップされない`pick`でもotherのパーミッションで使える。
  devices = [
    "/dev/nvidia-uvm"
    "/dev/nvidia0"
    "/dev/nvidiactl"
  ];
  withNvidia = lib.attrNames (lib.filterAttrs (_: c: c.local.nvidia) config.containers);
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        {
          options.local.nvidia = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "NVIDIAのGPUをこのコンテナへ渡すか。";
          };

          config = lib.mkIf config.local.nvidia {
            allowedDevices = map (node: {
              inherit node;
              modifier = "rw";
            }) devices;
            bindMounts =
              lib.genAttrs devices (device: {
                hostPath = device;
                isReadOnly = false;
              })
              // {
                # ドライバのユーザランドのライブラリはホストのものを使う。
                # コンテナの中で用意すると、ホストのカーネルモジュールと版がずれる。
                "/run/opengl-driver" = {
                  hostPath = "/run/opengl-driver";
                  isReadOnly = true;
                };
              };
          };
        }
      )
    );
  };

  # ドライバが無いとデバイスも無く、コンテナはbind mountに失敗して起動できない。
  # ブートテストのVMはGPUを積んでいないものとして評価するので、積んでいるホストだけで確かめる。
  config.assertions = [
    {
      assertion = withNvidia != [ ] && config.local.gpus != [ ] -> config.hardware.nvidia.enabled;
      message = "GPUを渡すコンテナ(${lib.concatStringsSep ", " withNvidia})には、NVIDIAのドライバを有効にする必要があります。";
    }
  ];
}
