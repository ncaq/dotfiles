{ config, ... }:
{
  # 同一btrfsファイルシステムに複数インスタンスを向けてはいけないが、
  # rootとnoaは完全に独立したファイルシステムなので問題ない。
  services.beesd.filesystems = {
    root = {
      spec = "/";
      # 検出粒度よりメモリ消費を優先して1GBに抑える。
      # 2TB SSD全域に対しては約32KB粒度で、
      # それ未満の細かい重複は見逃す。
      hashTableSizeMB = 1024;
    };
    noa = {
      spec = "/mnt/noa";
      # 検出粒度よりメモリ消費を優先して1GBに抑える。
      # 容量全域(4台のRAID1C3で約10.9TiB)に対しては約170KB粒度と粗いが、
      # HDDでは細かい重複まで共有するほど空き領域の断片化が進むため、
      # 粗い粒度は断片化抑制の面ではむしろ好都合。
      hashTableSizeMB = 1024;
      extraOptions = [
        # HDDではスレッドを増やしすぎるとシークが増えるだけなので、
        # `nixos/kernel/bees.nix`の共通の設定の例外として、
        # スレッド数の上限を物理コア数に抑える。
        # 2スレッドに絞ると、
        # HDDの使用率が10%前後でほぼ遊んでいるのに、
        # ワーカはカーネル側の`LOGICAL_INO`による逆引きでCPUを使うか、
        # `--throttle-factor`の待ちに入って、
        # 小さいエクステントの走査がほとんど進まない。
        # 読み込みは`read_policy`が`pid`なのでスレッドが多いほどミラーに分散しやすい。
        "--thread-count"
        (toString config.local.cpuCores)
      ];
    };
  };
}
