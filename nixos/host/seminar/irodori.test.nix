# Irodori-TTSのコンテナの中身が、インターネットに繋がらなくても文章を音声にできて、
# ホストからだけ繋がることを確認します(`irodori.nix`)。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config pkgs;
  inherit (config.local.irodori) port;
  address = config.machineAddresses.irodori;
  # どのマシンにも割り当てていない、同じ範囲のアドレスです。
  strangerAddress = "fdf2:a855:5a3f:100::ff";

  # 実機ではvethで届く相手を、1つのリンクにまとめて繋ぎます。
  mkNetwork = name: addresses: {
    enable = true;
    # テスト用のリンクは、オンラインと判定されるまで待つと時間切れになります。
    wait-online.enable = false;
    networks."10-${name}" = {
      matchConfig.Name = name;
      # 送信元を指定しない接続には、先頭のアドレスだけが使われるようにします。
      addresses = lib.imap0 (index: guest: {
        Address = "${guest}/64";
        DuplicateAddressDetection = "none";
        PreferredLifetime = if index == 0 then "forever" else 0;
      }) addresses;
    };
  };
in
testers.runNixOSTest {
  name = "seminar-irodori";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにします。
  node.pkgsReadOnly = false;
  defaults.nixpkgs.pkgs = lib.mkDefault pkgs;

  containers = {
    irodori = {
      imports = localLib.containerDefinitions seminar "irodori";
      virtualisation.interfaces.eth0.vlan = 1;
      systemd.network = mkNetwork "eth0" [ address.guest6 ];
    };
    peer = {
      virtualisation.interfaces.peer.vlan = 1;
      services.resolved.enable = false;
      systemd.network = mkNetwork "peer" [
        address.host6
        strangerAddress
      ];
    };
  };

  testScript = localLib.nixosTestScript.fromFile ./irodori.test.py {
    symbols = [
      "irodori"
      "peer"
    ];
    args = {
      address = address.guest6;
      inherit port;
      host = address.host6;
      stranger = strangerAddress;
      check_command = config.services.mackerel-agent.settings.plugin.checks.irodori.command;
    };
  };
}
