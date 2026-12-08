/**
  ホスト側のsocketで受けた接続を`systemd-socket-proxyd`で転送先へ中継するサービスの`serviceConfig`を作る関数を、
  `socketProxyd`として他のモジュールへ渡す。

  `container-socket-activation.nix`のオンデマンド起動の中継と、
  `nixos/host/seminar/samba.nix`の常に起動するコンテナへの中継で共用して、
  片方だけ直した写しが残らないようにする。
  転送先のIPv6アドレスは角括弧で囲まずに書く必要がある。
  関数自身が角括弧を足さないことは`container-socket-activation.exec-start.test.nix`が見ていて、
  呼び出し側が角括弧付きのアドレスを渡さないことは関数の中の`assert`が評価の時に見る。

  ```nix
  systemd.services.foo-proxy.serviceConfig = socketProxyd {
    address = "fdf2:a855:5a3f:100::11";
    port = 8080;
  };
  ```

  受け取ったソケットと転送先へのTCP接続を仲介するだけなので、
  capabilityもファイルシステムへのアクセスも要らず、ハードニングをそのまま適用できる。
  使う側は、起動の待ち方や再起動の方針だけを`//`で重ねる。

  # 引数

  - `address`: 転送先のIPv6アドレス。角括弧で囲まない
  - `port`: 転送先のポート
*/
{
  lib,
  config,
  hardening,
  ...
}:
{
  _module.args.socketProxyd =
    { address, port }:
    # 角括弧付きで渡されても評価は通り、中継だけが失敗するので、ここで止める。
    assert lib.assertMsg (
      !lib.hasInfix "[" address
    ) "socketProxyd: 転送先のアドレスを角括弧で囲まずに渡してください: ${address}";
    hardening.network
    // {
      # systemd-socket-proxydは`bin/`ではなく`lib/systemd/`に配置されるため、
      # `lib.getExe'`は使えない。
      # PID 1と別ビルドにならないように、稼働中のsystemdと同じパッケージから取る。
      #
      # IPv6アドレスを角括弧で囲まずに書くのは間違いではない。
      # systemd-socket-proxydは最後の`:`より前をそのまま名前解決に渡すので、
      # `[::1]:80`は`[::1]`という名前として引かれて失敗し、`::1:80`なら通る。
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${address}:${toString port}";
      DynamicUser = true;
    };
}
