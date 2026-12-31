# `rerun-with-backoff.nix`が、成功で終わったサービスをすぐ起動し直して、
# 失敗が続く時だけ間隔を伸ばすことを確認します。
#
# ランナのコンテナは秘密情報が無いとテストでは起動しないので、
# 決まった順に成功と失敗を返すサービスを対象にして、起動した時刻の間隔を見ます。
# ランナはジョブを終えるたびにこの経路で登録し直すので、
# 成功の後に起動し直されなくなると、ジョブを1つ終えた所でランナが居なくなります。
{ testers, localLib }:
testers.runNixOSTest {
  name = "rerun-with-backoff";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { pkgs, ... }:
    {
      imports = [ ./rerun-with-backoff.nix ];
      local.rerunWithBackoff = [ "flaky" ];
      systemd.services.flaky = {
        serviceConfig = {
          StateDirectory = "flaky";
          # 起動した回数に応じて、失敗、失敗、1秒動いて成功、失敗の順に終わり、5回目からは動き続けます。
          # 起動した時刻を1行ずつ記録します。
          ExecStart = pkgs.writeShellScript "flaky" ''
            count=$(wc -l < "$STATE_DIRECTORY/starts" 2>/dev/null || echo 0)
            date +%s.%N >> "$STATE_DIRECTORY/starts"
            case "$count" in
              0 | 1 | 3) exit 1 ;;
              2) sleep 1 ;;
              *) sleep infinity ;;
            esac
          '';
        };
      };
    };

  testScript = localLib.nixosTestScript.fromFile ./rerun-with-backoff.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
  };
}
