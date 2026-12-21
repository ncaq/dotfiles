/**
  コンテナの再作成をまたいで残すディレクトリ。

  コンテナのルートは起動のたびに作り直されるので、
  残すものはここに並べて、seminarのディレクトリをbind mountしてもらう。
  ここは宣言だけで、
  seminarの側のディレクトリを作ってコンテナへ渡すのは`nixos/host/seminar/ynspise.nix`。

  システムはここに並べなくても残る。
  `/nix/var/nix/profiles`がseminarのプロファイルのディレクトリなので、
  `nixos-rebuild switch`で作った世代はコンテナを再起動しても消えない。
*/
{
  lib,
  config,
  username,
  ...
}:
{
  options.local.guestPersist = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          user = lib.mkOption {
            type = lib.types.str;
            default = "root";
            description = "所有するユーザ。このホストのユーザの名前。";
          };
          group = lib.mkOption {
            type = lib.types.str;
            default = "root";
            description = "所有するグループ。このホストのグループの名前。";
          };
          mode = lib.mkOption {
            type = lib.types.strMatching "0[0-7]{3}";
            default = "0700";
            description = "ディレクトリのモード。";
          };
          onlyOnCreate = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              所有者とモードを作る時にだけ使って、既にあるディレクトリでは変えないか。
              中身を外から流し込むディレクトリのように、所有者とモードを流し込む側が決めるものに使う。
            '';
          };
        };
      }
    );
    default = { };
    description = ''
      コンテナの再作成をまたいで残すディレクトリ。
      属性名はこのホストの中のパス。
      コンテナを動かすホストが読んで、自分のディレクトリをbind mountする。
    '';
  };

  config.local.guestPersist = {
    # 作業するリポジトリも、ツールの状態やキャッシュも、ここに入る。
    ${config.users.users.${username}.home} = {
      user = username;
      inherit (config.users.users.${username}) group;
    };
    # MuseのVMのホームを、VMと同じパスのまま流し込む先(`home/muse/home-backup.nix`)。
    # 履歴はseminarがこのコンテナの残すディレクトリごと取るスナップショットに任せて、
    # ここには最新の状態だけを置く。
    # VMの中のファイルはrootの所有なので、流し込む側はsudoを通したrootとして書き込み、
    # 所有者とモードはVMのものをそのまま残す。
    # このディレクトリ自体の所有者とモードも流し込みで決まるので、作った後は変えない。
    "/home/hatch".onlyOnCreate = true;
    # 消えると起動のたびに別のノードとしてtailnetへ参加し直すことになる。
    "/var/lib/tailscale" = { };
    # sshdのホスト鍵(`ssh.nix`)。
    # nixpkgsの鍵を作るスクリプトがディレクトリを`0755`にするので、それに合わせる。
    # `0700`にすると、seminarのtmpfilesと中のスクリプトが起動のたびに書き換え合う。
    # 秘密鍵のファイルは`ssh-keygen`が`0600`で作る。
    ${config.local.ssh.hostKeyDirectory}.mode = "0755";
  };
}
