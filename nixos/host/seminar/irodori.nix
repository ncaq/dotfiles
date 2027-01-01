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
  cfg = config.local.irodori;
  addr = config.machineAddresses.irodori;
  inherit (cfg) hostName port;

  # 4ステップで計算し終えるように蒸留されたモデル。
  # 元のモデルは40ステップかかるが、常用漢字の読みの正解率はほとんど変わらない。
  # 声を言葉で指定することはできないので、声は録音から作ったファイルで渡す。
  #
  # Ryzen 5 7600で、7.6秒の音声が0.5秒でできる。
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

  # 声の名前から、声のファイルへの対応。
  #
  # どれも実在の人の録音ではなく、蒸留していないモデルに言葉で説明して作らせた声。
  # その声で読ませた音声から、`irodori-cpu voice`でファイルを作っている。
  # 同じ説明と乱数の種でも、計算するCPUが違うと同じ声になるとは限らないので、ファイルの方を残す。
  voices = {
    # 説明は「落ち着いた若い女性の声。柔らかく聞き取りやすい。」で、乱数の種は1。
    calm-woman-1 = ./irodori-voice/calm-woman-1.gguf;
  };
in
{
  options.local.irodori = {
    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      default = 8080;
      description = "コンテナの中でサーバが待ち受けるポート。";
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "irodori";
      description = "`clients`のコンテナの中から繋ぐ時の名前。名前は`/etc/hosts`でだけ引ける。";
    };

    url = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "http://${hostName}:${toString port}/v1";
      description = "`clients`のコンテナの中から使う、OpenAI互換のAPIのURL。";
    };

    modelName = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # サーバがモデルのファイルの中身から決める名前。
      default = "irodori-tts-v5-mf";
      description = "サーバが名乗るモデルの名前。";
    };

    defaultVoice = lib.mkOption {
      type = lib.types.enum (lib.attrNames voices);
      readOnly = true;
      default = "calm-woman-1";
      description = "特に選ぶ理由が無い時に使う声の名前。";
    };

    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "hass" ];
      description = ''
        読み上げを使うコンテナの名前。
        ここに書いたコンテナの中からだけ、`url`へ繋がる。
      '';
    };
  };

  config = {
    containers = {
      irodori.config = {
        systemd.services.irodori = {
          description = "Irodori-TTS server with OpenAI compatible API";
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          serviceConfig = hardening.network // {
            # 状態を持たないので固定のユーザは要らない。
            DynamicUser = true;
            # 全てのアドレスで待ち受けて、接続元はfirewallで絞る。
            ExecStart = lib.escapeShellArgs (
              [
                (lib.getExe pkgs.irodori-cpu)
                "serve"
                "${model}"
                "--host"
                "::"
                "--port"
                (toString port)
              ]
              ++ lib.concatLists (
                lib.mapAttrsToList (name: file: [
                  "--add-voice"
                  "${name}=${file}"
                ]) voices
              )
            );
            Restart = "on-failure";
            RestartSec = "5s";
          };
        };

        # Tailscale Serveの転送と監視は、vethのホスト側のアドレスから来る。
        networking.firewall.extraInputRules = lib.concatMapStrings (source: ''
          ip6 saddr ${source} tcp dport ${toString port} accept comment "Irodori-TTS"
        '') ([ addr.host6 ] ++ map (name: config.machineAddresses.${name}.guest6) cfg.clients);
      };
    }
    // lib.genAttrs cfg.clients (_: {
      config.networking.hosts.${addr.guest6} = [ hostName ];
    });

    local = {
      machineEgress = {
        # 要求に応答するだけで、自分から外へ出る理由が無い。
        irodori = { };
      }
      // lib.genAttrs cfg.clients (_: {
        destinations = [
          {
            address = addr.guest6;
            tcpPorts = [ port ];
          }
        ];
      });

      # サーバに認証は無いが、tailnetの端末は全て自分のものなので付けない。
      tailscaleServe.services.irodori = {
        service = "svc:irodori";
        label = "Irodori-TTS";
        address = addr.guest6;
        inherit port;
      };
    };

    # 長い文章の要求が溜まっても、他のサービスを巻き込まないように上限を設ける。
    # 普段の使用量は1GBに届かないので、十分に大きい大雑把な値。
    # `MemoryHigh`を付けない理由は`faster-whisper.nix`と同じ。
    systemd.services."container@irodori".serviceConfig = {
      MemoryMax = "8G";
      MemorySwapMax = "8G";
    };
  };
}
