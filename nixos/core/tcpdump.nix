{
  config,
  username,
  ...
}:
{
  # tcpdumpをpcapグループで実行できるようにする。
  programs.tcpdump.enable = true;
  users.users.${username}.extraGroups = [ config.security.wrappers.tcpdump.group ];
}
