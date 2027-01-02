# 実機のGarageが、止まる時に要求を処理していない接続をすぐに閉じて、
# 処理中の要求には最後まで答えることを確認します(`garage.patch`)。
#
# パッチは当たってもビルドが通るだけで、
# 接続を閉じなくなると、構成の切り替えで止まる時間が静かに延びます。
# 逆に閉じすぎると、再起動のたびに処理中のアップロードが失敗します。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar.config.containers.garage.config.services.garage) settings;
  portOf = address: lib.toInt (lib.last (lib.splitString ":" address));
  adminToken = "test-admin-token";
in
testers.runNixOSTest {
  name = "seminar-garage";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにします。
  node.pkgsReadOnly = false;

  containers.machine =
    { pkgs, ... }:
    {
      imports = localLib.containerDefinitions seminar "garage";
      # 実機ではホストが秘密情報から作ってcredentialとして渡すので、テストの値に差し替えます。
      services.garage.environmentFile = lib.mkForce (
        pkgs.writeText "garage-env" ''
          GARAGE_RPC_SECRET=${lib.concatStrings (lib.replicate 64 "0")}
          GARAGE_ADMIN_TOKEN=${adminToken}
          GARAGE_METRICS_TOKEN=test-metrics-token
        ''
      );
    };

  testScript = localLib.nixosTestScript.fromFile ./garage.test.py {
    symbols = [ "machine" ];
    args = {
      s3_port = portOf settings.s3_api.api_bind_addr;
      admin_port = portOf settings.admin.api_bind_addr;
      admin_token = adminToken;
    };
  };
}
