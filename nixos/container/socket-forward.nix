/**
  常に起動しているNixOS Containerのポートを、
  ホストの同じ番号のポートへ中継するproxyを、
  `containers.<name>.local.socketForward`の宣言から生成する。

  ```nix
  containers.forgejo.local.socketForward.ssh.port = 2222;
  ```

  `<name>-<protocol>-proxy.socket`がホストの全てのアドレスで待ち受けて、
  `<name>-<protocol>-proxy.service`がコンテナ側のIPv6アドレスへ中継する。
  繋いでよい相手は、使う側が`networking.firewall`で絞る。

  # `socket-activation.nix`との使い分け

  ソケットとコンテナのどちらがどちらに従うかが逆になる。

  - `socketForward`: ソケットがコンテナに従う。コンテナが止まっている間は待ち受けない
  - `socketActivation`: ソケットへの接続がコンテナを起動する。コンテナが止まっていても待ち受ける
*/
{
  lib,
  config,
  socketProxyd,
  ...
}:
let
  proxyOf =
    containerName: container: protocol:
    { port }:
    let
      name = "${containerName}-${protocol}-proxy";
      containerService = "container@${containerName}.service";
      # アドレスの無いコンテナへは中継できない。
      # そのまま文字列へ埋め込むと原因の分からないエラーで評価が止まるので、理由を添えて止める。
      address =
        if container.localAddress6 == null then
          throw "containers.${containerName}.local.socketForward: 中継先になる`localAddress6`がありません。`machineAddresses.${containerName}`を宣言してください"
        else
          container.localAddress6;
    in
    {
      services.${name} = {
        description = "Forward ${protocol} connections to the ${containerName} container";
        requires = [ containerService ];
        after = [ containerService ];
        serviceConfig = socketProxyd { inherit address port; };
      };
      sockets.${name} = {
        description = "Socket forwarded to ${protocol} of the ${containerName} container";
        # ポートだけを書くと、IPv4とIPv6の両方のホストの全てのアドレスで待ち受ける。
        # tailnetのアドレスは起動の時点ではまだ無いことがあるので、アドレスを指定しては待ち受けない。
        listenStreams = [ (toString port) ];
        # コンテナを止める時はソケットも止める。
        # ソケットが待ち受けたままだと、コンテナを止めている間に届いた接続がproxyを起動して、
        # proxyの`requires`がコンテナの起動を引き込む。
        # 手で止めたコンテナが勝手に起動するだけでなく、
        # 構成の切り替えでは、新しいユニットを読み込む前にコンテナが古い定義で動き続けるか起動し直して、
        # 新しい定義が反映されないまま切り替えが成功で終わる。
        #
        # `partOf`はジョブとしての停止と再起動だけを伝えるので、
        # コンテナの中の`poweroff`のようにコンテナが自分で止まった時のために`StopPropagatedFrom`も書く。
        # `bindsTo`は、ソケットの起動がコンテナの起動を引き込むので使わない。
        partOf = [ containerService ];
        unitConfig.StopPropagatedFrom = [ containerService ];
        wantedBy = [
          # switch-to-configurationは変更されたソケットを起動し直さないが、
          # `sockets.target`が求めるソケットのうち動いていないものは起動する。
          "sockets.target"
          # 上の2つは止まったソケットを起動しないので、コンテナを起動した時に待ち受けへ戻す。
          containerService
        ];
      };
    };
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options.local.socketForward = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options.port = lib.mkOption {
                type = lib.types.port;
                description = "コンテナ側とホスト側で共通のポート番号。";
              };
            }
          );
          default = { };
          description = ''
            ホストのポートからこのコンテナへ中継するproxyの定義。
            キーは中継するプロトコルの名前で、ユニットの名前に使う。
          '';
        };
      }
    );
  };

  config.systemd = lib.mkMerge (
    lib.concatLists (
      lib.mapAttrsToList (
        containerName: container:
        lib.mapAttrsToList (proxyOf containerName container) container.local.socketForward
      ) config.containers
    )
  );
}
