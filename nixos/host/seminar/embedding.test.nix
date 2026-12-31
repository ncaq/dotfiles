# 埋め込みのサーバが、GPUが無ければCPUで動き続けずに起動に失敗して、
# 長すぎる入力を切り詰めて、宣言した相手からだけ繋がることを確認します(`embedding.nix`)。
#
# テストのサンドボックスにはGPUが無いので、計算の中身はCPUで確かめます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config pkgs;
  inherit (config.local.embedding) port clients modelName;
  address = config.machineAddresses.embedding;
  clientAddresses = map (name: config.machineAddresses.${name}.guest6) clients;
  # どのマシンにも割り当てていない、同じ範囲のアドレスです。
  strangerAddress = "fdf2:a855:5a3f:100::ff";

  definitions = localLib.containerDefinitions seminar "embedding";
  command = config.containers.embedding.config.systemd.services.llama-cpp.serviceConfig.ExecStart;
  gpuFlag = "--device CUDA0";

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
assert lib.assertMsg (clients != [ ]) "埋め込みを使うコンテナがありません";
assert lib.assertMsg (lib.hasInfix gpuFlag command) "GPUを名指しする引数がありません: ${command}";
# VRAMが足りない時に層をCPUへ回さないことは、GPUが無いと動かして確かめられません。
assert lib.assertMsg (
  lib.hasInfix "--fit off" command && lib.hasInfix "--gpu-layers all" command
) "VRAMが足りない時に起動を失敗させる引数がありません: ${command}";
assert lib.assertMsg (lib.all (
  name: lib.elem "container@embedding.service" config.systemd.services."container@${name}".after
) clients) "埋め込みを使うコンテナが、埋め込みを使えるようになる前に起動します";
testers.runNixOSTest {
  name = "seminar-embedding";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにします。
  node.pkgsReadOnly = false;
  defaults.nixpkgs.pkgs = lib.mkDefault pkgs;

  containers = {
    # 実機の構成そのままです。
    gpuless.imports = definitions;
    server = {
      imports = definitions;
      virtualisation.interfaces.eth0.vlan = 1;
      systemd = {
        network = mkNetwork "eth0" [ address.guest6 ];
        services.llama-cpp.serviceConfig.ExecStart = lib.mkForce (
          lib.replaceStrings [ gpuFlag ] [ "--device none" ] command
        );
      };
    };
    peer = {
      virtualisation.interfaces.peer.vlan = 1;
      services.resolved.enable = false;
      systemd.network = mkNetwork "peer" ([ address.host6 ] ++ clientAddresses ++ [ strangerAddress ]);
    };
  };

  testScript = localLib.nixosTestScript.fromFile ./embedding.test.py {
    symbols = [
      "gpuless"
      "server"
      "peer"
    ];
    args = {
      address = address.guest6;
      inherit port;
      model = modelName;
      allowed_sources = [ address.host6 ] ++ clientAddresses;
      stranger = strangerAddress;
      check_command = config.services.mackerel-agent.settings.plugin.checks.embedding.command;
    };
  };
}
