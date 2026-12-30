# faster-whisperのコンテナの中身が、インターネットに繋がらなくても音声を文字に起こせて、
# 無音からは何も聞き取らず、
# 宣言した相手からだけ繋がり、認識した文章をjournalに残さないことを確認します(`faster-whisper.nix`)。
#
# テストのサンドボックスにはGPUが無いので、CPUで推論します。
# CUDAで動くことは実機でしか確かめられません。
# 自宅LANからホストのポートへ繋がることは、`tailnet-only-proxy.test.nix`が見ます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config pkgs;
  inherit (config.local.fasterWhisper) port clients;
  address = config.machineAddresses.faster-whisper;
  clientAddresses = map (name: config.machineAddresses.${name}.guest6) clients;
  # どのマシンにも割り当てていない、同じ範囲のアドレスです。
  strangerAddress = "fdf2:a855:5a3f:100::ff";

  # 声だと分かれば足りるので、発音の良し悪しは問いません。
  speech = pkgs.runCommand "faster-whisper-test-speech.wav" { } ''
    ${lib.getExe pkgs.espeak-ng} -v ja -w $out 'おはようございます。きょうは、いいてんきですね。'
  '';

  # 実機ではvethやホストの転送で届く相手を、1つのリンクにまとめて繋ぎます。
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
assert lib.assertMsg (clients != [ ]) "faster-whisperを使うコンテナがありません";
testers.runNixOSTest {
  name = "faster-whisper";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにします。
  node.pkgsReadOnly = false;
  defaults.nixpkgs.pkgs = lib.mkDefault pkgs;

  containers = {
    whisper = {
      imports = localLib.containerDefinitions seminar "faster-whisper";
      services.wyoming.faster-whisper.servers.main = {
        device = lib.mkForce "cpu";
        # CPUは`float16`に対応しません。
        # 同じオプションは後のものが使われるので、実機の他の引数を残したまま型だけを変えます。
        extraArgs = lib.mkAfter [
          "--compute-type"
          "int8"
        ];
      };
      virtualisation.interfaces.eth0.vlan = 1;
      systemd.network = mkNetwork "eth0" [ address.guest6 ];
    };
    peer = {
      virtualisation.interfaces.peer.vlan = 1;
      services.resolved.enable = false;
      systemd.network = mkNetwork "peer" ([ address.host6 ] ++ clientAddresses ++ [ strangerAddress ]);
    };
  };

  testScript = localLib.nixosTestScript.fromFile ./faster-whisper.test.py {
    symbols = [
      "whisper"
      "peer"
    ];
    args = {
      address = address.guest6;
      inherit port;
      allowed_sources = [ address.host6 ] ++ clientAddresses;
      stranger = strangerAddress;
      check_command = config.services.mackerel-agent.settings.plugin.checks.faster-whisper.command;
      speech_file = speech;
    };
  };
}
