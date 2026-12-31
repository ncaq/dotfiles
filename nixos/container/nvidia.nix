/**
  NVIDIAのGPUで計算するコンテナへ、推論に必要な最小限のデバイスとドライバを渡す。

  ```nix
  containers.ollama.local.nvidia = true;
  ```
*/
{
  lib,
  pkgs,
  config,
  hardening,
  ...
}:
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

  config = {
    # ドライバが無いとデバイスも無く、コンテナはbind mountに失敗して起動できない。
    # ブートテストのVMはGPUを積んでいないものとして評価するので、積んでいるホストだけで確かめる。
    assertions = [
      {
        assertion = withNvidia != [ ] && config.local.gpus != [ ] -> config.hardware.nvidia.enabled;
        message = "GPUを渡すコンテナ(${lib.concatStringsSep ", " withNvidia})には、NVIDIAのドライバを有効にする必要があります。";
      }
    ];

    systemd.services = lib.mkIf (withNvidia != [ ]) (
      {
        # ドライバはデバイスノードをudevのルールの`RUN`で作らせるので、
        # いつ揃うかをユニットの順序では待てない。
        # 揃う前にコンテナが起動すると、短い間に失敗を繰り返して、起動の回数の上限で止まったままになる。
        # ルールと同じコマンドで先に作る。既に揃っていれば何もしない。
        #
        # コンテナのユニットの`preStart`では、`DevicePolicy`に止められて作れない。
        nvidia-device-nodes = {
          description = "Create NVIDIA device nodes for containers";
          # カーネルモジュールはここで読み込まれる。
          after = [ "systemd-modules-load.service" ];
          serviceConfig = removeAttrs hardening.isolated [ "PrivateDevices" ] // {
            Type = "oneshot";
            ExecStart = [
              # 255は`nvidiactl`の番号。
              "${lib.getExe' pkgs.nvidia-modprobe "nvidia-modprobe"} -c 255 -c 0"
              "${lib.getExe' pkgs.nvidia-modprobe "nvidia-modprobe"} -u -c 0"
            ];
            CapabilityBoundingSet = [
              "CAP_CHOWN"
              "CAP_FOWNER"
              "CAP_MKNOD"
            ];
          };
        };
      }
      // lib.listToAttrs (
        map (
          name:
          lib.nameValuePair "container@${name}" {
            requires = [ "nvidia-device-nodes.service" ];
            after = [ "nvidia-device-nodes.service" ];
          }
        ) withNvidia
      )
    );
  };
}
