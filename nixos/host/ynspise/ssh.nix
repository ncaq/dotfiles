{
  lib,
  config,
  options,
  ...
}:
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
    #
    # 変えるのは置き場所だけで、作る鍵の種類と大きさはnixpkgsの既定のままにする。
    # 既定の一覧をここへ書き写さずに、オプションの既定値のパスだけを差し替える。
    # どの種類を作るかは上流の判断に任せるのが一番安全で、
    # 上流が既定を変えた時にも、何もしなくても追従する。
    # どの鍵で認証するかも接続元の既定の優先順に任せて、特定の種類へ誘導しない。
    services.openssh.hostKeys = map (
      key: key // { path = "${cfg.hostKeyDirectory}/${baseNameOf key.path}"; }
    ) options.services.openssh.hostKeys.default;
  };
}
