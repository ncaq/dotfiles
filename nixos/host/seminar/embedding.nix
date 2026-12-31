/**
  文章を埋め込みのベクトルに変えるサーバを、GPUで動かすNixOS Containerの定義。

  llama.cppのサーバがOpenAI互換のAPIで受け付ける。
  今使っているのはOpen WebUIのRAGだけ。

  Ollamaで動かさないのは、
  下の専用のビルドだとOllamaがこのGPUを対象外と判定して、黙ってCPUで動かすため。
*/
{
  pkgs,
  lib,
  config,
  localLib,
  ...
}:
let
  cfg = config.local.embedding;
  addr = config.machineAddresses.embedding;
  inherit (cfg) hostName port;

  # GTX 1650はTuringだがTensor Coreを持たない。
  # 通常のビルドではTensor Coreのある前提の経路に入って遅いので、
  # llama.cppが起動時の警告で勧める構成にして、Pascal向けの行列積を使わせる。
  # CUDA 13はcompute 6.1向けにコンパイルできないので、CUDA 12を使う。
  #
  # Knowledgeのチャンクで測ると、
  # 通常のビルドの1806トークン/秒に対して、この構成では4383トークン/秒。
  # Ryzen 5 7600のCPUでは1147トークン/秒だった。
  package =
    (pkgs.llama-cpp.override {
      cudaSupport = true;
      cudaPackages = pkgs.cudaPackages_12;
    }).overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [
          # 1度に計算できる長さを超えた入力を、エラーにせずに切り詰める。
          # 上流は1件でも超えていると、まとめて送られた要求の全体を失敗させる。
          # Open WebUIは文字数でチャンクに分けるので、512トークンを超えるものが混ざる。
          # Knowledgeを1000文字で分けて数えると、10011件のうち409件が超えていた。
          ./embedding.patch
        ];
        # 同じ変数を2回渡すと、後のものが使われる。
        cmakeFlags = old.cmakeFlags ++ [
          (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "61-virtual")
          (lib.cmakeBool "GGML_CUDA_FORCE_MMQ" true)
        ];
        # 上流のテストはGPUを使わず、変えた所を何も確かめないのに、ビルドの時間を大きく伸ばす。
        doCheck = false;
      });

  # モデルの選定はblue-promptのKnowledge 10011チャンクと20問での実測に基づく。
  # multilingual-e5-largeはtop3命中率0.70/MRR 0.605で、
  # 測った中のMRR首位はbge-m3の0.640だった。
  # 差は20問では統計的に語れないため、
  # 埋め込み済みのKnowledgeをそのまま使えるe5-largeを維持して、
  # モデルの乗り換えはblue-prompt#196の決着に任せる。
  #
  # 量子化をq8_0にするのは、f32との精度差が無い一方で、このGPUでは最も速いため。
  # f16の行列積はcuBLASがこのGPUで極端に遅く、f32の1/6程度の速さしか出ない。
  #
  # このGGUFが正しい変換であることは、
  # 精度の実測に使ったregistryのjeffh/intfloat-multilingual-e5-large:q8_0と、
  # 同じ文書の埋め込みのコサイン一致度が平均・最小とも1.000000であることで確認した。
  # ref https://github.com/ncaq/blue-prompt/issues/171
  model = localLib.fetchHuggingFace pkgs {
    owner = "soichisumi";
    repo = "multilingual-e5-large-Q8_0-GGUF";
    rev = "aefacc2937c5710d215b9d20e1a02f0df0f79555";
    file = "multilingual-e5-large-q8_0.gguf";
    hash = "sha256-b8CGpD+p+adm7mZDEuzy8wH/JMifhmxkk25bTFCZs74=";
  };
  # モデルが学習された最大の長さ。
  maxTokens = 512;

  # `/health`は、モデルを読み込み終えるまで503を返す。
  waitReady = pkgs.writeShellApplication {
    name = "embedding-wait-ready";
    runtimeInputs = with pkgs; [
      coreutils
      curl
    ];
    text = ''
      until curl --silent --fail --max-time 5 --output /dev/null 'http://[::1]:${toString port}/health'; do
        # GPUに載らずにサーバが終了した時は、時間切れを待たずに失敗させる。
        kill -0 "$MAINPID"
        sleep 0.2
      done
    '';
  };
in
{
  options.local.embedding = {
    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      default = 8080;
      description = "コンテナの中でサーバが待ち受けるポート。";
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "embedding";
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
      default = "multilingual-e5-large:q8_0";
      description = "サーバが名乗るモデルの名前。";
    };

    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "open-webui" ];
      description = ''
        埋め込みを使うコンテナの名前。
        ここに書いたコンテナの中からだけ、`url`へ繋がる。
      '';
    };
  };

  config = {
    containers = {
      embedding = {
        local.nvidia = true;
        # サーバの準備が終わるまで起動も終わらないので、
        # ホストの負荷が高い時に既定の1分で止められないように余裕を持たせる。
        # 止められると、変換し終えたGPU向けのコードも消えて、次も最初からになる。
        timeoutStartSec = "5min";
        config = {
          services.llama-cpp = {
            enable = true;
            inherit package;
            settings = {
              # ホストと他のコンテナからはIPv6で繋ぐ。
              host = "::";
              inherit port;
              model = toString model;
              alias = cfg.modelName;
              embedding = true;

              # GPUに全ての層が載らなければ、CPUで動き続けずに起動に失敗させる。
              #
              # - 名指ししたデバイスが見付からなければ、引数の誤りとして終了する
              # - 既定の`fit`は、VRAMが足りないと一部の層を黙ってCPUへ回すので切る。
              #   切っておくと、VRAMを確保できずに終了する
              device = "CUDA0";
              gpu-layers = "all";
              fit = "off";

              # 平均プーリングのモデルは、1件の入力を複数回に分けて計算できない。
              ctx-size = maxTokens;
              batch-size = maxTokens;
              ubatch-size = maxTokens;
              parallel = 1;

              # 使わない入口と、外への通信を閉じる。
              no-ui = true;
              no-slots = true;
              offline = true;
            };
          };

          systemd.services.llama-cpp = {
            # GPU向けのコードは最初の起動でドライバが変換して、15秒ほどかかる。
            # コンテナが起動している間は、サーバの再起動では変換し直さないようにする。
            environment.CUDA_CACHE_PATH = "/var/cache/llama-cpp";
            serviceConfig = {
              # 要求に答えられるようになるまで、起動を終えたことにしない。
              # コンテナも中の起動が終わるまで起動中のままなので、
              # 下で後に並べているコンテナは、埋め込みを使える状態で起動する。
              ExecStartPost = lib.getExe waitReady;
              # コンテナの`timeoutStartSec`より短くする。
              # 時間切れになるのをこのサービスだけに留めて、コンテナの起動は終わらせる。
              TimeoutStartSec = "4min";
              # nixpkgsのモジュールは300秒空けるので、一時的な失敗でも長く止まってしまう。
              RestartSec = lib.mkForce "5s";
            };
          };

          # ホストからの接続は監視のもの。
          networking.firewall.extraInputRules = lib.concatMapStrings (source: ''
            ip6 saddr ${source} tcp dport ${toString port} accept comment "Embedding"
          '') ([ addr.host6 ] ++ map (name: config.machineAddresses.${name}.guest6) cfg.clients);
        };
      };
    }
    // lib.genAttrs cfg.clients (_: {
      config.networking.hosts.${addr.guest6} = [ hostName ];
    });

    systemd.services = {
      # 大きな要求が溜まっても、他のサービスを巻き込まないように上限を設ける。
      # 普段の使用量は1GBに届かないので、十分に大きい大雑把な値。
      # `MemoryHigh`を付けない理由は`faster-whisper.nix`と同じ。
      "container@embedding".serviceConfig = {
        MemoryMax = "8G";
        MemorySwapMax = "8G";
      };
    }
    # 使う側は、埋め込みを使えるようになってから起動する。
    # 埋め込みが起動に失敗しても他の機能は使えるように、`requires`にはしない。
    // lib.listToAttrs (
      map (
        name:
        lib.nameValuePair "container@${name}" {
          wants = [ "container@embedding.service" ];
          after = [ "container@embedding.service" ];
        }
      ) cfg.clients
    );

    local = {
      machineEgress = {
        # 要求に応答するだけで、自分から外へ出る理由が無い。
        embedding = { };
      }
      // lib.genAttrs cfg.clients (_: {
        destinations = [
          {
            address = addr.guest6;
            tcpPorts = [ port ];
          }
        ];
      });

      # 変えたビルドなので、どのキャッシュにも無い。
      hotCacheJobs.llama-cpp-embedding = package;
    };
  };
}
