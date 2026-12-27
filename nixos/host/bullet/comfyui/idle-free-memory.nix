# アイドル中のComfyUIにメモリを解放させる常駐プロセスを、コンテナの中で動かす。
#
# 外部由来のコードと同じ空間へ自分のコードを入れることになるが、
# 隔離の観点でも中に置いて構わない。
# このプロセスが持つ権限はComfyUIのAPIを叩けることだけで、
# それは同じ空間にいるComfyUI自身が最初からできることである。
{ pkgs, ... }:
{
  containers.comfyui.config =
    { config, ... }:
    {
      systemd = {
        packages = [ pkgs.comfyui-idle-free-memory ];
        services.comfyui-idle-free-memory = {
          # NixOSは`systemd.packages`のユニットの`[Install]`を見ないので、ここで有効にする。
          wantedBy = [ "multi-user.target" ];
          # ユニットの既定は8188なので今は同じ値だが、ポートを変えた時に追従させる。
          environment.COMFYUI_AUTHORITY = "localhost:${toString config.services.comfyui.port}";
        };
      };
    };
}
