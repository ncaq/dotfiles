{ lib, config, ... }:
let
  cfg = config.local.ssh;
in
{
  options.local.ssh.hostKeyDirectory = lib.mkOption {
    type = lib.types.path;
    readOnly = true;
    default = "/var/lib/sshd-host-keys";
    description = ''
      sshdのホスト鍵を置くディレクトリ。
      コンテナの再作成をまたいで残す(`persist.nix`)。
    '';
  };

  config = {
    # 全てのホストで受け入れるholder(`nixos/core/ssh.nix`)に加えて、MuseのVMからのsshを受け入れる。
    # MuseのVMから入れるホストはここだけにする。
    local.ssh.acceptedHolders = [ "muse" ];

    # ホスト鍵を既定の`/etc/ssh`ではなく残すディレクトリに置く。
    # `/etc`はコンテナの起動のたびに作り直されるので、
    # そのままだとホスト鍵が毎回変わって、接続元の`known_hosts`と食い違う。
    # 種類は1つで足りるので、nixpkgsの既定のうちRSAは作らない。
    services.openssh.hostKeys = [
      {
        type = "ed25519";
        path = "${cfg.hostKeyDirectory}/ssh_host_ed25519_key";
      }
    ];
  };
}
