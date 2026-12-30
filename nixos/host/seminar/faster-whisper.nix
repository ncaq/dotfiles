/**
  音声を文字に起こすサーバを、Wyomingプロトコルで公開するNixOS Containerの定義。

  faster-whisperという名前は、サーバのソフトウェアのwyoming-faster-whisperから取っている。
  Whisper以外のモデルも動かせるもので、使うモデルとは関係が無い。

  WyomingはHTTPではなく、JSONの行と音声のバイト列を流す独自のTCPのプロトコルで、
  OpenAI互換のAPIしか話せないクライアントからは使えない。

  Wyomingには認証も暗号化も無いので、繋いでよい相手を入口ごとに絞る。

  - tailnetからは、Tailscale Serviceの`svc:faster-whisper`の`port`番へ繋ぐ
  - 自宅LANからは、ホストの`port`番へ繋ぐ
  - 他のコンテナからは、`local.fasterWhisper.clients`に書いたものだけが直接繋ぐ
*/
{
  pkgs,
  pkgs-unstable,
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

  # モデルを読むには、stableにあるものより新しいsherpa-onnxが要る。
  package = pkgs-unstable.wyoming-faster-whisper.overridePythonAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      # 以下の2つを変える。
      #
      # - 声が無ければ、認識せずに空の文章を返す。
      #   上流は`--vad-clip`で声が見付からないと、元の音声をそのまま認識する。
      #   モデルは物音にも何かの言葉を当てはめるので、
      #   音声アシスタントが話しかけられたと取り違える。
      # - 認識した文章を既定のログに書かない。
      #   家の中で話したことが、ホストのjournalに溜まっていくため。
      ./faster-whisper.patch
    ];
  });

  # 日本語専用のモデル。
  # 必ず30秒分を計算するWhisperと違って、声の長さの分しか計算しないので、
  # 短い命令をCPUだけですぐに認識できる。
  #
  # Nix storeから渡す。
  # 手元に無いモデルは、サーバが起動する時にインターネットから取得するので、
  # コンテナの出口を開けることになる。
  #
  # sherpa-onnxの作者が公開している変換ではなく、有志の変換を使う。
  # 前者はdecoderに`mode`という入力が増えていて、sherpa-onnxの2.0.4までは動かせない。
  modelName = "Haas-ja-v1.5-sherpa-onnx-int8-fast";
  models = pkgs.linkFarm "faster-whisper-models" (
    lib.mapAttrs'
      (
        file: hash:
        lib.nameValuePair "${modelName}/${file}" (
          localLib.fetchHuggingFace pkgs {
            owner = "mikasa0231";
            repo = modelName;
            rev = "6f056441f35d650261e86f0a9d19b65fd7419bf8";
            inherit file hash;
          }
        )
      )
      {
        "decoder.onnx" = "sha256-sKLqbBIqRLpOuvjtpfFmx941mNyBZo348jLBmPqF1xc=";
        "encoder.tuned.onnx" = "sha256-K8kPK/86He4p3umKeHSxvKr6gjlZ1MIK4qYP4zE2n28=";
        "joiner.onnx" = "sha256-LKE0OoXF1Ic/wgzpLzpr38+IH/JHSRaiEJ8yZ7UyGDs=";
        "tokens.txt" = "sha256-7HixPF2fFWzw1f29a1rsV4VoDzGckmMMEdXRGxS4OoQ=";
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
              # モデルの形式に対応する、sherpa-onnxで計算する。
              sttLibrary = "sherpa";
              # モデルのパスを直接渡さずに、置き場所の中の名前で指定する。
              # サーバの3.11.0からは、`/`を含むとHugging Faceのリポジトリの名前として扱われる。
              model = modelName;
              language = "ja";
              device = "cpu";
              extraArgs = [
                "--download-dir"
                "${models}"
                "--cpu-threads"
                (toString config.local.cpuCores)
                # 声の無い前後の区間を落としてから認識する。
                "--vad-clip"
                "sherpa"
                # 声が無いと判断すると何も認識しないので、
                # 雑音の中の短い返事を聴き逃さないように、既定より声と認めやすくする。
                "--vad-clip-threshold"
                "0.3"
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

    # サーバは、クライアントが申告した長さの分だけ、確かめずにメモリへ溜める。
    # 繋げる機器の1台がおかしくなっても、他のサービスを巻き込まないように上限を設ける。
    # 普段の使用量より十分に大きい、大雑把な値。
    #
    # スワップを使ってでも認識を続けてほしいが、ホストのスワップを使い切る前には止める。
    # `MemoryHigh`は付けない。
    # 暴走したサーバが絞られるだけで止まらず、応答しないまま残って再起動もしなくなる。
    systemd.services."container@faster-whisper".serviceConfig = {
      MemoryMax = "8G";
      MemorySwapMax = "8G";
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
