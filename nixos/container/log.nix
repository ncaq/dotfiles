/**
  全てのコンテナの中のjournalを、ホストの受け手のソケットへ送らせる。
  送り方と理由は`nixos/isolate/journal-forward.nix`に、
  ホストでの受け方と読み方は`nixos/isolate/machine-log.nix`に書いている。

  ホストの`/run/machine-log/<名前>/socket`を、
  コンテナの`/run/machine-log/socket`として見せる。
  ソケットだけでなくディレクトリごと見せるのは、
  受け手のソケットが作り直されてもコンテナから同じパスで届くようにするため。

  # コンソール

  コンテナのコンソールに流れるブートの表示は、
  これまで通り既定のjournalの`container@<名前>.service`に入る。
  `journalctl --unit`で読む。

  microVMと違って、コンソールに`LogNamespace`を付けて分けてはいない。
  付けるとコンテナが起動しなくなる。
  systemdはnamespaceのソケットを見せるためにサービスをマウント名前空間へ入れるが、
  その中ではnspawnの`--ephemeral`が、
  `Failed to create ephemeral snapshot: Too many open files`で失敗する。
  ブートテストのpostgresqlのコンテナで確かめた。
  コンテナのコンソールに流れるのはブートの表示だけなので、分けていない。
*/
{
  lib,
  config,
  journalForward,
  ...
}:
let
  # コンテナへ見せるソケットを置く、ホストのディレクトリ。
  socketDirOf = name: "/run/machine-log/${name}";
  # コンテナの中から見たソケットと、そのディレクトリ。
  inherit (journalForward) containerSocket;
  guestSocketDir = dirOf containerSocket;
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          config = {
            # 読み取り専用で渡しても、UNIXソケットへの接続には書き込みのマウントは要らない。
            # `privateUsers = "pick"`のコンテナからはホストのrootの所有に見えないが、
            # ディレクトリは`0755`でソケットは誰でも繋げる`0666`なので届く。
            bindMounts.${guestSocketDir} = {
              hostPath = socketDirOf name;
              isReadOnly = true;
            };
            # 構成をホストの外に持つコンテナ(`template.nix`)には入れられないので、
            # そのコンテナの構成が自分で同じパスへ送る。
            config = lib.mkIf (config.flake == null) (journalForward.guestModule containerSocket);
          };
        }
      )
    );
  };

  config = {
    local.machines = lib.mapAttrs (name: _: {
      logSocket = "${socketDirOf name}/socket";
    }) config.containers;

    systemd.services = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "container@${name}" {
        # bind mountするディレクトリはソケットと一緒に作られるので、
        # ソケットが無いとコンテナが起動しない。
        requires = [ "machine-log-receiver@${name}.socket" ];
        after = [ "machine-log-receiver@${name}.socket" ];
      }
    ) config.containers;
  };
}
