/**
  ホスト側のsocketで受けた接続を`systemd-socket-proxyd`で転送先へ中継するサービスの`serviceConfig`を作る関数を、
  `socketProxyd`として他のモジュールへ渡す。

  `socket-activation.nix`のオンデマンド起動の中継と、
  `socket-forward.nix`の常に起動するコンテナへの中継で共用して、
  片方だけ直した写しが残らないようにする。
  使う側は、起動の待ち方や再起動の方針だけを`//`で重ねる。

  ホストの外から繋がせるポートをコンテナへ届ける時も、
  `containers.<name>.forwardPorts`のDNATではなくこの中継を使う。
  DNATされた接続はinputではなくforwardを通り、
  nixos-fwのforwardチェインでは`ct status dnat accept`が先に評価されるので、
  インタフェースや送信元で絞るinputのfirewallの規則が掛からない。
  ホストのsocketで受けてから中継すれば、
  繋いでよい相手をホストのinputのfirewallで絞れる。
  代わりにコンテナの側からは全ての接続がvethのホスト側のアドレスから来たように見える。

  ```nix
  systemd.services.foo-proxy.serviceConfig = socketProxyd {
    address = "fdf2:a855:5a3f:100::11";
    port = 8080;
  };
  ```

  `address`は転送先のIPv6アドレスで、角括弧で囲まない。
  コンテナへ中継する時は、同じくここで渡す`proxyTargetAddress`で求める。
*/
{
  lib,
  config,
  hardening,
  ...
}:
{
  # 中継先になる、コンテナ側のIPv6アドレスを返す。
  # `optionName`は、中継を宣言した`containers.<name>.local`のオプションの名前。
  #
  # アドレスの無いコンテナへは中継できない。
  # そのまま文字列へ埋め込むと原因の分からないエラーで評価が止まるので、理由を添えて止める。
  _module.args.proxyTargetAddress =
    { containerName, optionName }:
    let
      inherit (config.containers.${containerName}) localAddress6;
    in
    if localAddress6 == null then
      throw "containers.${containerName}.local.${optionName}: 中継先になる`localAddress6`がありません。`machineAddresses.${containerName}`を宣言してください"
    else
      localAddress6;

  _module.args.socketProxyd =
    { address, port }:
    # 角括弧付きで渡されても評価は通り、中継だけが失敗するので、ここで止める。
    assert lib.assertMsg (
      !lib.hasInfix "[" address
    ) "socketProxyd: 転送先のアドレスを角括弧で囲まずに渡してください: ${address}";
    # 受け取ったソケットと転送先へのTCP接続を仲介するだけなので、
    # capabilityもファイルシステムへのアクセスも要らず、ハードニングをそのまま適用できる。
    hardening.network
    // {
      # systemd-socket-proxydは`bin/`ではなく`lib/systemd/`に配置されるため、
      # `lib.getExe'`は使えない。
      #
      # IPv6アドレスを角括弧で囲まずに書くのは間違いではない。
      # systemd-socket-proxydは最後の`:`より前をそのまま名前解決に渡すので、
      # `[::1]:80`は`[::1]`という名前として引かれて失敗し、`::1:80`なら通る。
      # 角括弧を足していないことは`socket-activation.exec-start.test.nix`が見ている。
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${address}:${toString port}";
      DynamicUser = true;
    };
}
