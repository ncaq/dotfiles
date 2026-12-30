/**
  音声を文字に起こすfaster-whisperを、Wyomingプロトコルで公開するNixOS Containerの定義。

  WyomingはHTTPではなく、JSONの行と音声のバイト列を流す独自のTCPのプロトコルで、
  OpenAI互換のAPIしか話せないクライアントからは使えない。

  Wyomingには認証も暗号化も無いので、繋いでよい相手を入口ごとに絞る。

  - tailnetからは、Tailscale Serviceの`svc:faster-whisper`の`port`番へ繋ぐ
  - 自宅LANからは、ホストの`port`番へ繋ぐ
  - 他のコンテナからは、`local.fasterWhisper.clients`に書いたものだけが直接繋ぐ
*/
{
  pkgs,
  lib,
  config,
  localLib,
  ...
}:
let
  cfg = config.local.fasterWhisper;
  addr = config.machineAddresses.faster-whisper;
  inherit (cfg) hostName port;
  inherit (config.local) lan;

  # テストVMのようにドライバの無いホストではCPUで推論する。
  # GTX 1650の速度はCPUと大きくは変わらないが、
  # 専用のVRAMを使って、メインメモリとCPUを他のサービスに空けておける。
  enableCuda = config.hardware.nvidia.enabled;
  # 推論に必要な最小限だけを渡す。理由は`nixos/ollama/container.nix`と同じ。
  nvidiaDevices = [
    "/dev/nvidia-uvm"
    "/dev/nvidia0"
    "/dev/nvidiactl"
  ];

  # CUDA版の依存は、CUDAチームのキャッシュ(`lib/nix-caches.nix`)から取れる。
  package =
    (if enableCuda then pkgs.pkgsCuda else pkgs).wyoming-faster-whisper.overridePythonAttrs
      (old: {
        # 認識した文章をjournalに残さない。
        # サーバは認識した文章をINFOのログへそのまま書くので、
        # 家の中で話したことがホストのjournalに溜まっていく。
        # ユニットの`LogFilterPatterns`は、NixOS Testのコンテナの中で試すと効かなかったので、書き出す側を変える。
        postPatch = (old.postPatch or "") + ''
          substituteInPlace wyoming_faster_whisper/dispatch_handler.py \
            --replace-fail "_LOGGER.info(text)" "_LOGGER.debug(text)"
        '';
      });

  # モデルはNix storeから渡す。
  # 名前で指定すると初回の起動でHugging Faceから取得するので、
  # コンテナの出口をインターネットへ開けることになる。
  model = pkgs.linkFarm "faster-whisper-large-v3-turbo" (
    lib.mapAttrs
      (
        file: hash:
        localLib.fetchHuggingFace pkgs {
          owner = "dropbox-dash";
          repo = "faster-whisper-large-v3-turbo";
          rev = "0a363e9161cbc7ed1431c9597a8ceaf0c4f78fcf";
          inherit file hash;
        }
      )
      {
        "config.json" = "sha256-sCU+psDTvqax4Z6RoCrP07U/RGc2Lvy1o+axbJs6m34=";
        "model.bin" = "sha256-52Yg+D1fW2nv09h+PcGAwb0h35++us/UM15eHvzAGNo=";
        "preprocessor_config.json" = "sha256-fMxixvJ2WvHztGwAybWJRCaDWgUCHIucAe7LbftUJxE=";
        "tokenizer.json" = "sha256-KXsTNyrEORYoVkT7loet08xi7ioa22DaPcJcyUwYcf0=";
        "vocabulary.json" = "sha256-xpJg8qsm1lm3w5j5orK0jtDfFsO0fXMmeC/Zy6cWkME=";
      }
  );
in
{
  options.local.fasterWhisper = {
    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      # Wyomingの音声認識のサーバで慣例になっている番号。
      default = 10300;
      description = "Wyomingプロトコルで待ち受けるポート。コンテナ側とホスト側で共通。";
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "faster-whisper";
      description = "`clients`のコンテナの中から繋ぐ時の名前。名前は`/etc/hosts`でだけ引ける。";
    };

    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "hass" ];
      description = ''
        音声認識を使うコンテナの名前。
        ここに書いたコンテナの中からは、`hostName`の名前で繋がる。
      '';
    };
  };

  config = {
    containers = {
      faster-whisper = {
        # 繋いでよい相手は下の`networking.firewall.extraInputRules`で絞る。
        local.socketForward.wyoming.port = port;
        allowedDevices = lib.optionals enableCuda (
          map (node: {
            inherit node;
            modifier = "rw";
          }) nvidiaDevices
        );
        bindMounts = lib.mkIf enableCuda (
          lib.genAttrs nvidiaDevices (device: {
            hostPath = device;
            isReadOnly = false;
          })
          // {
            "/run/opengl-driver" = {
              hostPath = "/run/opengl-driver";
              isReadOnly = true;
            };
          }
        );
        config = {
          services.wyoming.faster-whisper = {
            inherit package;
            servers.main = {
              enable = true;
              uri = "tcp://[::]:${toString port}";
              # 広告はホストのavahiに任せる(下の`services.avahi`)。
              # サーバ自身の広告はIPv4にしか対応していない上に、
              # コンテナの中から出してもvethの先の自宅LANには届かない。
              zeroconf.enable = false;
              sttLibrary = "faster-whisper";
              model = "${model}";
              language = "ja";
              device = if enableCuda then "cuda" else "cpu";
              extraArgs = [
                # CTranslate2の文書ではGTX 1650でも`int8`を含む型を使えるが、
                # 実際には起動はしても、認識のたびに`CUBLAS_STATUS_NOT_SUPPORTED`で失敗する。
                # 同じ版のCUDA 13.5とモデルでも、RTX 5090では動く。原因は分かっていない。
                # `float32`は4GiBのVRAMに載らない。
                #
                # GTX 16シリーズでは`float16`の出力が壊れるという報告があるが、
                # seminarのGTX 1650では正しく認識できることを確かめている。
                # https://github.com/SYSTRAN/faster-whisper/issues/1372
                "--compute-type"
                (if enableCuda then "float16" else "int8")
                # 声の無い区間を落としてから認識する。
                # Whisperは無音や雑音にも「ご視聴ありがとうございました」のような決まり文句を返す。
                # 音声アシスタントが物音で起きた時に、それを話しかけられた言葉として扱ってしまう。
                "--vad-filter"
              ];
            };
          };

          systemd.services.wyoming-faster-whisper-main.serviceConfig = {
            # nixpkgsのモジュールは再起動を設定していない。
            Restart = "on-failure";
            RestartSec = "5s";
          };

          # ホストの中継とTailscale Serveの転送と監視は、vethのホスト側のアドレスから来る。
          networking.firewall.extraInputRules = lib.concatMapStrings (source: ''
            ip6 saddr ${source} tcp dport ${toString port} accept comment "Wyoming"
          '') ([ addr.host6 ] ++ map (name: config.machineAddresses.${name}.guest6) cfg.clients);
        };
      };
    }
    // lib.genAttrs cfg.clients (_: {
      config.networking.hosts.${addr.guest6} = [ hostName ];
    });

    local = {
      machineEgress = {
        # 繋いできたクライアントへ応答するだけで、自分から外へ出る理由が無い。
        # 乗っ取られても、聞き取った音声や文章を外へ送れない。
        faster-whisper = { };
      }
      // lib.genAttrs cfg.clients (_: {
        destinations = [
          {
            address = addr.guest6;
            tcpPorts = [ port ];
          }
        ];
      });

      tailscaleServe.services.faster-whisper = {
        service = "svc:faster-whisper";
        label = "faster-whisper";
        protocol = "tcp";
        address = addr.guest6;
        inherit port;
      };
    };

    networking.firewall.extraInputRules = ''
      iifname "${lan.interface}" ip saddr ${lan.ipv4Subnet} tcp dport ${toString port} accept comment "Wyoming from LAN"
      iifname "${lan.interface}" ip6 saddr fe80::/10 tcp dport ${toString port} accept comment "Wyoming from LAN link-local IPv6"
      # mDNSはホストのグローバルなIPv6アドレスも返して、クライアントはそちらを先に試す。
      # インターネットからも届くアドレスなので開けないが、
      # 黙って落とすと時間切れまで待たされるので、すぐに拒否してIPv4へ切り替えさせる。
      iifname "${lan.interface}" ip6 saddr != fe80::/10 tcp dport ${toString port} reject with tcp reset comment "Wyoming over global IPv6"
    '';

    # 自宅LANのWyomingのクライアントが、アドレスを書かずに見付けられるようにする。
    services.avahi.extraServiceFiles.wyoming-faster-whisper = ''
      <?xml version="1.0" standalone="no"?>
      <!DOCTYPE service-group SYSTEM "avahi-service.dtd">
      <service-group>
        <name replace-wildcards="yes">faster-whisper on %h</name>
        <service>
          <type>_wyoming._tcp</type>
          <port>${toString port}</port>
        </service>
      </service-group>
    '';
  };
}
