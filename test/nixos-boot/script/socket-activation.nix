# 実機が宣言した`nixos/container/socket-activation.nix`のproxyが、
# コンテナの宣言と噛み合っていることを確認します。
# proxy自体の振る舞い(待ち受けるアドレスと中継)は、
# モジュールのテスト(`nixos/container/socket-activation.test.nix`)で見ています。
#
# proxyを宣言したコンテナは、ブート時には起動しない設定になります。
# その設定は`nixos/container/template.nix`の既定値との優先度の組み合わせで決まるので、
# どちらかを書き換えると、GPUを掴むコンテナがブート時に起動するようになります。
# テストVMではコンテナが起動できないので、それでも評価とブートは通ったまま退行します。
{ lib, config, ... }:
let
  # 対象はユニットの名前ではなく、コンテナの`local.socketActivation`の宣言から選びます。
  # `local.socketForward`のように、常に起動しているコンテナへ中継する`-proxy`のsocketもあるからです。
  activated = lib.filterAttrs (_: c: (c.local.socketActivation or null) != null) config.containers;
  listenStreams = lib.concatLists (
    lib.mapAttrsToList (
      containerName: container:
      let
        name = "${containerName}-proxy";
        socket = config.systemd.sockets.${name};
        execStart = config.systemd.services.${name}.serviceConfig.ExecStart;
        # `<アドレス>:<ポート>`の最後の`:`で分けます。
        target = lib.last (lib.splitString " " execStart);
        targetParts = lib.splitString ":" target;
        targetPort = lib.last targetParts;
        targetAddress = lib.concatStringsSep ":" (lib.init targetParts);
        # ポートはホスト側とコンテナ側で共通です。
        expectedAddress = container.localAddress6;
        expectedPort = lib.last (lib.splitString ":" (lib.head socket.listenStreams));
      in
      assert lib.assertMsg (
        targetAddress == expectedAddress
      ) "${name}: ExecStartから読んだ転送先のアドレス${targetAddress}がコンテナのアドレス${expectedAddress}と一致しません";
      assert lib.assertMsg (
        targetPort == expectedPort
      ) "${name}: ExecStartから読んだ転送先のポート${targetPort}が待ち受けのポート${expectedPort}と一致しません";
      assert lib.assertMsg (!container.autoStart) "${name}: socketで起動するコンテナが`autoStart`でブート時にも起動します";
      socket.listenStreams
    ) activated
  );
in
if activated == { } then null else { listen_streams = listenStreams; }
