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
  proxyTargetAddress,
  socketProxyd,
  ...
}:
let
  proxyOf =
    containerName: protocol:
    { port }:
    let
      name = "${containerName}-${protocol}-proxy";
      containerService = "container@${containerName}.service";
      address = proxyTargetAddress {
        inherit containerName;
        optionName = "socketForward";
      };
    in
    {
      services = {
        ${name} = {
          description = "Forward ${protocol} connections to the ${containerName} container";
          # `requires`では、コンテナが自分で止まった時にこのserviceだけが残る。
          # 残ったserviceは待ち受けのファイル記述子を持ったままなので、ポートが開いたままになり、
          # コンテナを起動し直しても、systemdは動いているserviceのソケットの起動を拒む。
          bindsTo = [ containerService ];
          after = [ containerService ];
          # 既定では構成の切り替えの最初に、このserviceと一緒にソケットも止められて、
          # コンテナが動いていても、切り替えの最後まで繋がらなくなる。
          stopIfChanged = false;
          serviceConfig = socketProxyd { inherit address port; };
        };
        # 上の`stopIfChanged`を切ると、ソケットの定義が変わっても、切り替えでは起動し直されない。
        # コンテナごと再起動させて、下の`partOf`でソケットも新しい定義で起動し直させる。
        ${lib.removeSuffix ".service" containerService}.restartTriggers = [
          config.systemd.units."${name}.socket".unit
        ];
      };
      sockets.${name} = {
        description = "Socket forwarded to ${protocol} of the ${containerName} container";
        # ポートだけを書くと、IPv4とIPv6の両方のホストの全てのアドレスで待ち受ける。
        # tailnetのアドレスは起動の時点ではまだ無いことがあるので、アドレスを指定しては待ち受けない。
        listenStreams = [ (toString port) ];
        # コンテナを止める時はソケットも止める。
        # ソケットが待ち受けたままだと、コンテナを止めている間に届いた接続がproxyを起動して、
        # proxyの`bindsTo`がコンテナの起動を引き込むので、手で止めたコンテナが勝手に起動する。
        #
        # `partOf`はジョブとしての停止と再起動だけを伝えるので、
        # コンテナの中の`poweroff`のようにコンテナが自分で止まった時のために`StopPropagatedFrom`も書く。
        # ソケットに`bindsTo`を書くと、ソケットの起動がコンテナの起動を引き込むので使わない。
        partOf = [ containerService ];
        unitConfig.StopPropagatedFrom = [ containerService ];
        wantedBy = [
          # switch-to-configurationは変更されたソケットを起動し直さないが、
          # `sockets.target`が求めるソケットのうち動いていないものは起動する。
          "sockets.target"
          # `partOf`と`StopPropagatedFrom`は止まったソケットを起動しないので、
          # コンテナを起動した時に待ち受けへ戻す。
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
        containerName: container: lib.mapAttrsToList (proxyOf containerName) container.local.socketForward
      ) config.containers
    )
  );
}
