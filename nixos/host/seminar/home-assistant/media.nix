/**
  chihiro共有を、Home Assistantのメディアとして見せる。

  Home Assistantはインターネットに公開しているので、
  乗っ取られても共有のファイルを書き換えたり消したりできないように、読み取り専用で渡す。
  引き換えに、画面からのアップロードと削除もできない。

  見える範囲を利用者ごとに分ける仕組みは上流に無い。
  ログインできる利用者は、共有の全ての画像と動画と音声を見られる。

  noaがマウントできない時は、コンテナごと起動しない。
  その時はサーバ全体の非常事態なので、Home Assistantだけを動かし続ける仕組みは作らない。
*/
{ config, username, ... }:
let
  chihiroPath = "/mnt/noa/chihiro";
  videoPath = "${chihiroPath}/Videos";
  user = config.users.users.${username};
  owner = "${toString user.uid} ${toString config.users.groups.${user.group}.gid}";
in
{
  # `media_dirs`に書いたディレクトリが1つでも無いと、
  # Home Assistantは設定の検証に失敗して、自動化の動かないリカバリモードで起動する。
  #
  # 所有者を数値で書くのは、コンテナの中の構成だけを動かすテストがこのルールを使い、
  # コンテナの中には共有の持ち主のユーザが居ないから。
  systemd.tmpfiles.rules = map (path: "d ${path} 0755 ${owner} -") [
    chihiroPath
    videoPath
  ];

  containers.hass = {
    local.idmapBindMounts.${chihiroPath}.hostPath = chihiroPath;
    config = {
      # 画面にはキーではなくディレクトリの名前が出る。
      services.home-assistant.config.homeassistant.media_dirs = {
        local = chihiroPath;
        video = videoPath;
      };
      # LANの機器と直に話すので、乗っ取られた時に、共有のファイルまで読まれないようにする。
      systemd.services.matterjs-server.serviceConfig.InaccessiblePaths = [ chihiroPath ];
    };
  };
}
