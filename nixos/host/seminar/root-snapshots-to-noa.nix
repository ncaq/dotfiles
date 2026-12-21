# snapperが取得済みのrootのスナップショットをnoaへ転送する。
# システムドライブ故障時の復旧と、
# 容量逼迫時の退避先を兼ねる。
# 転送の仕組みは`snapshots-to-noa.nix`にある。
# 全ホストに共通のrootの設定は`nixos/kernel/snapper.nix`にあり、
# seminarだけ転送元の上限をここで下げる。
{
  local.snapshotsToNoa.root = {
    # 古い世代はnoaに残るので、SSDの上では他のホストより少なくする。
    sourceLimit = {
      hourly = 10;
      daily = 7;
      monthly = 2;
      yearly = 2;
    };
    targetLimit = {
      daily = 30;
      monthly = 36;
      yearly = 10;
    };
    # 新しい世代は転送元のSSDにも残っていて、
    # 転送先に欲しいのは古い世代なので、1日に1回で足りる。
    # 0時ちょうどはその日の最初のスナップショットを作っている最中なので、少しずらす。
    onCalendar = "*-*-* 00:30:00";
  };
}
