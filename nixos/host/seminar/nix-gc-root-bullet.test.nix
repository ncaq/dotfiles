# bulletのGC rootの更新の本体(`nix-gc-root-bullet.nix`)の出口を絞る仕組みが、
# 実際に繋がっていることを確認します。
# 本体の動的なユーザのUIDは、systemdの`NFTSet`が起動した時にnftablesの集合へ入れます。
# systemdは受け付けない`NFTSet`を警告だけ出して無視し、集合の操作の失敗も無視するので、
# 繋がりが切れても本体は絞られないまま静かに動きます。
# テーブル名にハイフンを含めると、実際にそうなります。
#
# どの宛先を落とすかのルールの中身は、同じルールを使う`github-runner/build-egress.test.nix`が見ます。
# ここでは本体のUIDがそのルールへ回ることだけを見ます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) pkgs config;
  serviceName = "nix-gc-root-bullet";
  inherit (config.systemd.services.${serviceName}.serviceConfig) NFTSet DynamicUser;
  # `user:<family>:<table>:<set>`の形です。
  table = lib.elemAt (lib.splitString ":" NFTSet) 2;
in
testers.runNixOSTest {
  name = "nix-gc-root-bullet-egress";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  containers.machine = {
    networking.nftables = {
      enable = true;
      tables.${table} = { inherit (config.networking.nftables.tables.${table}) family content; };
    };
    # 本体そのものはGitHubへ繋ぐので、中身だけを差し替えます。
    systemd.services.${serviceName}.serviceConfig = {
      inherit NFTSet DynamicUser;
      ExecStart = "${lib.getExe' pkgs.coreutils "sleep"} infinity";
    };
  };

  testScript = localLib.nixosTestScript.fromFile ./nix-gc-root-bullet.test.py {
    symbols = [ "machine" ];
    args.unit = "${serviceName}.service";
  };
}
