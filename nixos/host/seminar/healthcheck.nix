{ config, ... }:
let
  user = config.serviceUser.healthcheck;
in
{
  # ヘルスチェックに使うシステムユーザ。
  # Mackerelのエージェント(`mackerel.nix`)とそのチェックはこのユーザで動きます。
  users = {
    users.healthcheck = {
      inherit (user) uid;
      group = "healthcheck";
      isSystemUser = true;
    };
    groups.healthcheck.gid = user.gid;
  };

  postgresClient = [ "healthcheck" ];
}
