/**
  文章を日本語の音声にするサーバを、OpenAI互換のAPIで公開するNixOS Containerの定義。

  モデルはIrodori-TTSで、irodori-cpuがCPUだけで動かす。
  公式のサーバを使わないのは、
  PyTorchで動くのでこのホストのGPUのVRAMには載らず、CPUでは音声の長さの何倍も時間がかかるため。
*/
{
  pkgs,
  lib,
  config,
  hardening,
  localLib,
  ...
}:
let
  addr = config.machineAddresses.irodori;
  inherit (config.local.irodori) port;

  # 4ステップで計算し終えるように蒸留されたモデル。
  # 元のモデルは40ステップかかるが、常用漢字の読みの正解率はほとんど変わらない。
  # 声を言葉で指定することはできないので、声は録音から作ったファイルで渡す。
  #
  # Nix storeから渡す。
  # 名前で指定すると、手元に無いモデルをインターネットから取得するので、
  # コンテナの出口を開けることになる。
  model = localLib.fetchHuggingFace pkgs {
    owner = "sakasegawa";
    repo = "Irodori-TTS-v5-Small-MF-GGUF";
    rev = "6b7f6db8ff613a2c176af66abca74abef3164246";
    file = "Irodori-TTS-1.3B-MF-v5-Q8_0.gguf";
    hash = "sha256-T0kJEFiPbKYxZaOXyCL3Q11DiDC7y7aLNmgslrFj1Qc=";
  };
in
{
  options.local.irodori.port = lib.mkOption {
    type = lib.types.port;
    readOnly = true;
    default = 8080;
    description = "コンテナの中でサーバが待ち受けるポート。";
  };

  config = {
    containers.irodori.config = {
      systemd.services.irodori = {
        description = "Irodori-TTS server with OpenAI compatible API";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        serviceConfig = hardening.network // {
          # 状態を持たないので固定のユーザは要らない。
          DynamicUser = true;
          # 全てのアドレスで待ち受けて、接続元はfirewallで絞る。
          ExecStart = lib.escapeShellArgs [
            (lib.getExe pkgs.irodori-cpu)
            "serve"
            "${model}"
            "--host"
            "::"
            "--port"
            (toString port)
          ];
          Restart = "on-failure";
          RestartSec = "5s";
        };
      };

      # ホストからの接続は監視のもの。
      networking.firewall.extraInputRules = ''
        ip6 saddr ${addr.host6} tcp dport ${toString port} accept comment "Irodori-TTS"
      '';
    };

    # 要求に応答するだけで、自分から外へ出る理由が無い。
    local.machineEgress.irodori = { };

    # 長い文章の要求が溜まっても、他のサービスを巻き込まないように上限を設ける。
    # 普段の使用量より十分に大きい、大雑把な値。
    # `MemoryHigh`を付けない理由は`faster-whisper.nix`と同じ。
    systemd.services."container@irodori".serviceConfig = {
      MemoryMax = "8G";
      MemorySwapMax = "8G";
    };
  };
}
