/**
  全てのコンテナの中のjournalを、ホストの受け手のソケットへ送らせる。
  送り方と理由は`nixos/isolate/journal-forward.nix`に書いている。

  # コンソール

  コンテナのコンソールに流れるブートの表示は、
  既定のjournalの`container@<名前>.service`に入る。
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
            # ソケットだけでなくディレクトリごと見せるのは、
            # 受け手のソケットが作り直されてもコンテナから同じパスで届くようにするため。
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

    # 送り先はsubmoduleへ足した定義と各コンテナの定義の合成で決まる。
    # 外れても、コンテナは動き続けてログだけが静かに残らなくなり、
    # 障害が起きて読もうとした時に初めて気付くことになる。
    # 構成をホストの外に持つコンテナの分は、そのコンテナを動かすモジュールが確かめる。
    assertions = lib.mapAttrsToList (name: c: {
      assertion =
        (c.config.services.journald.settings.Journal.ForwardToSocket or null) == containerSocket;
      message = "containers.${name}: 中のjournalをホストの受け手(${containerSocket})へ送る設定が入っていません";
    }) (lib.filterAttrs (_: c: c.flake == null) config.containers);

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
