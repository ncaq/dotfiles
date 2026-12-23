# 全てのmicroVMの起動を速くします。
#
# ホストの`microvm@<名前>.service`は`Type=notify`で、
# ゲストのsystemdが起動を終えて通知を送るまで起動中のままです。
# ゲストの起動にかかる時間が、そのままホストのブートの時間になります。
# 起動中のまま`microvm.host.startupTimeout`の150秒を過ぎると、
# ホストのsystemdがVMを強制終了して最初から起動し直すので、遅すぎると起動できなくなります。
# CIのブートテストはテストVMの中でさらにmicroVMを起動するので、
# 実機より遅く、この150秒までの余裕が小さくなります。
#
# ここに置くのは、どのmicroVMにも当てはまる、起動のたびに無駄になる時間を省く設定です。
{ lib, ... }:
let
  # systemdは`/proc/self/mountinfo`の変化を1秒に5回までしか処理せず、
  # 上限に達してから1秒が経つまで、マウントのユニットの開始を保留します。
  # 起動の直後はAPIファイルシステムやサービスごとの資格情報のマウントが続くので必ず上限に達して、
  # initrdではルートのマウントとストアのマウントが、何もせずに1秒近くずつ待たされます。
  #
  # この上限は、大量のマウントを持つホストでPID 1がmountinfoの読み直しに追われないためのものです。
  # マウントが数十個しか無いmicroVMでは守るものが無いので、起動中に達しない値まで上げます。
  # 上限を変える環境変数はsystemdの`docs/ENVIRONMENT.md`に書かれています。
  mountRateLimit = {
    SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST = "1000";
  };

  fastBoot = {
    # PID 1の環境変数はinitrdと本体で別の設定ファイルから読むので、両方に渡します。
    boot.initrd.systemd.managerEnvironment = mountRateLimit;
    systemd.managerEnvironment = mountRateLimit;

    boot.kernelParams = [
      # ルートがtmpfsのmicroVMには`/var/.updated`が残らないので、
      # systemdは起動のたびに「`/etc`や`/usr`が更新された直後の起動」と判定して、
      # `ConditionNeedsUpdate=`を持つユニットを動かします。
      # 実際に動くのはjournalのカタログの作り直しで、
      # `sysinit.target`の前に並ぶので、終わるまで後ろの全てのユニットが待ちます。
      # カタログは`journalctl -x`の説明文に使うだけで、
      # microVMのjournalはホストへ送ってホストで読むので使いません。
      # 判定を上書きして、更新が無かったものとして扱わせます。
      "systemd.condition_needs_update=0"
    ];
  };
in
{
  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.extraModules = [ fastBoot ];
      }
    );
  };
}
