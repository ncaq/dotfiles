# Ollamaを動かすNixOS Containerの定義。
{
  lib,
  pkgs-unstable,
  config,
  username,
  hardening,
  ...
}:
let
  port = 11434;
  dataDir = config.local.ollama.dataDir;
  enableCuda = config.local.ollama.enableCuda;
  # unstableのOllamaの版を上げる。
  # nixpkgsはmasterでもまだ0.40.19なので、
  # 0.40.21以上がnixos-unstableに届いたらこの上書きは消す。
  # その時は末尾の`local.hotCacheJobs`も見直す。
  bumpVersion =
    drv:
    drv.overrideAttrs (
      finalAttrs: old: {
        # Qwen4-35B-A3Bを動かすには0.40.21以上が要る。
        # registryの`qwen4`のconfigが`requires`に0.40.21を宣言している。
        version = "0.40.21";
        src = pkgs-unstable.fetchFromGitHub {
          owner = "ollama";
          repo = "ollama";
          tag = "v${finalAttrs.version}";
          hash = "sha256-Xz5NVnrMuJIWb5iMhsDB/66d2V4rzuiRJUI7nxVaznk=";
        };
        vendorHash = "sha256-uve9hwFUf+AJC05tu8R5jii6llDGyEe3ZCxnnvede78=";
        passthru = old.passthru // {
          # 0.40.21が同梱するQwen4に対応したllama.cpp。
          # Ollamaのソースの`LLAMA_CPP_VERSION`と一致しないとビルドが止まる。
          llamaCppVersion = "b12973";
          llamaCppSrc = pkgs-unstable.fetchFromGitHub {
            owner = "ggml-org";
            repo = "llama.cpp";
            tag = finalAttrs.passthru.llamaCppVersion;
            hash = "sha256-sgTY3x8G5wCiMdUd33k+OYpYAS4Z6Z3jnHBx0GTHZrc=";
          };
        };
      }
    );
  # unstableのOllamaを使う。
  # stableの0.40.3が同梱するllama.cppはPLaMo 3のトークナイザ`plamo3`を読めず、
  # unstableの0.40.15は読める。
  package = bumpVersion (
    if enableCuda then
      pkgs-unstable.ollama-cuda.override { inherit (config.local.ollama) cudaArches; }
    else
      pkgs-unstable.ollama-cpu
  );
  # 推論に必要な最小限だけを渡す。
  # NVIDIAのcharデバイスはioctl経由の攻撃面が広く、
  # このコンテナは認証のないHTTP APIをtailnetへ公開しているため、
  # モード設定用の`nvidia-modeset`とデバッグ用の`nvidia-uvm-tools`は渡さない。
  nvidiaDevices = [
    "/dev/nvidia-uvm"
    "/dev/nvidia0"
    "/dev/nvidiactl"
  ];
in
{
  # コンテナのvethのアドレス。
  # bulletとseminarで同じ値を使う。
  # seminarでは`nixos/host/seminar/machine-mapping.nix`の割り当てと重ならない値にしている。
  machineAddresses.ollama = {
    host6 = "fdf2:a855:5a3f:100::20";
    guest6 = "fdf2:a855:5a3f:100::21";
    # 手でpullするhf.coのモデルの配信元のcas-bridge.xethub.hf.co
    # (下の`local.machineEgress`を参照)。
    ipv4 = true;
  };

  # DynamicUserにはせずIDを固定する。
  # コンテナの中のGGUFの登録(`gguf-model-loader.nix`)が、
  # Ollama本体と同じユーザでデータ領域にマーカを書く。
  # bind mountしたデータ領域の所有者も、
  # ephemeralなコンテナの再作成をまたいで同じIDに揃っている必要がある。
  serviceUser.ollama = {
    uid = 501;
    gid = 501;
  };

  users.users.${username}.extraGroups = [ "ollama" ];

  containers.ollama = {
    local = {
      # ホスト側のsocketへの初回アクセスで起動する。
      socketActivation = {
        label = "Ollama";
        inherit port;
        healthPath = "/api/tags";
      };
      # 可変データを永続化する。
      persist = [ dataDir ];
    };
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
    config =
      { lib, pkgs, ... }:
      {
        services = {
          ollama = {
            enable = true;
            inherit package;
            user = "ollama";
            group = "ollama";
            # ホストからはIPv6で繋ぐ。
            host = "[::]";
            inherit port;
            # コンテナのIPはホスト内に閉じているため、tailnet外のLANからは到達できない。
            # 他のコンテナからはホストの`local.machineEgress`でこのアドレスを宛先に許した時だけ届く。
            # ComfyUIなどから推論を利用する構想があるため、
            # その時にコンテナ側で開け直さなくて済むようにこちらは開けておく。
            openFirewall = true;
            loadModels = config.local.ollama.loadModels;
            syncModels = false; # オンデマンド追加したモデルを残す。
            environmentVariables = {
              # GPUのホストはVRAMは貴重なので、
              # 使わなくなったらすぐにVRAMを解放する。
              # CPUのホストはメインメモリは大して貴重ではないので、
              # ディスクから読み直すのが嫌なので長く保つ。
              OLLAMA_KEEP_ALIVE = if enableCuda then "5m" else "15m";
              # contextの長さはモデルごとに`num_ctx`へ焼き込んでいる(`model.nix`)ので、
              # `OLLAMA_CONTEXT_LENGTH`で全てのモデルに共通の長さは決めない。
              # 設定しなければ、
              # 手でpullした`num_ctx`を持たないモデルの長さはOllamaがVRAMに合わせて自動で決め、
              # 読み込みに失敗すれば縮めて再試行する。
            }
            // lib.optionalAttrs enableCuda {
              # KVキャッシュをq8_0で量子化して、
              # 浮いたVRAMを重みの量子化を上げるのに回す。
              # bulletでの実測(`qwen3.8:27b-mtp-q4_K_M`, context 131072)では、
              # f16の27.1GiBに対しq8_0は23.8GiBで3.3GiB浮き、
              # 生成速度の低下は147から136.8トークン/秒の7%に留まる。
              # 同じ3.3GiBを重みに使うとq4_K_MをQ6_Kまで引き上げられるので、
              # KVを8bitに落とす損失より重みの精度を上げる利得の方が大きい。
              # 量子化にはflash attentionが要るが、
              # Ollamaは対応するモデルとGPUなら自動で有効にする。
              # q4_0まで落とすと更に2GiB浮くものの、
              # 長い文脈での劣化が目に見えるようになるので選ばない。
              # CPU推論のホストへは入れない。
              # メインメモリは貴重ではなく、
              # 量子化と復元の計算コストがそのまま生成速度に効いてしまう。
              OLLAMA_KV_CACHE_TYPE = "q8_0";
            }
            // lib.optionalAttrs (!enableCuda) {
              # CPUのホストでは同時に1つのモデルしか載せない。
              # 対話に使うQwen4の2つはそれぞれ約25GiBと約26GiBあり、
              # 2つ載るとコンテナのMemoryHigh(全体の50%で約31GiB)を超える。
              # nspawnの中では`/sys/fs/cgroup/memory.max`が`max`に見えるので、
              # Ollamaはcgroupの上限を知らず自分では入れ替えない。
              # GPUのホストはVRAMの見積もりで入れ替えるので要らない。
              #
              # 埋め込みのモデルも数に入るので、
              # Open WebUIの埋め込みと対話を両方受ける時は入れ替えが起きる。
              # 重みはページキャッシュに残るので読み直しは速く、
              # CPUのホストは速度を求めていないので許容する。
              OLLAMA_MAX_LOADED_MODELS = "1";
            };
          };
        };
        # nixpkgsのOllamaモジュールは固定ユーザを指定してもDynamicUserを有効にするため、
        # bind mountしたStateDirectoryを固定ユーザで扱えるように上書きする。
        systemd.services = {
          ollama.serviceConfig = {
            DynamicUser = lib.mkForce false;
            # StateDirectoryのモードは起動ごとにsystemdが強制するため、
            # tmpfilesで宣言するだけでは既定の0755へ戻されてしまう。
            StateDirectoryMode = "0750";
          };
          # nixpkgsのモジュールは取得するモデルが無い時はこのサービスを定義しない。
          # その時にこちらの上書きだけを入れると、`ExecStart`の無い壊れたユニットが残る。
          ollama-model-loader = lib.mkIf (config.local.ollama.loadModels != [ ]) {
            # GNU parallelがsystem userのnologin shellを使わないようにする。
            environment.SHELL = lib.getExe pkgs.bash;
            # OllamaのAPIへ`ollama pull`を頼むだけなので、ネットワーク通信の他は閉じる。
            # データ領域には触らないので、nixpkgsの既定のDynamicUserのまま動かす。
            # GNU parallelはホームに`.parallel`を作ろうとするが、
            # 作れなくても警告を出すだけでpullは進む。
            serviceConfig = hardening.network;
          };
        };
      };
  };

  systemd = {
    services."container@ollama".serviceConfig = {
      # OSや他の処理のための分を残したCPU予算を使う。
      # CPU推論のホストではメモリを大量に使うため、
      # 推論の速度よりホスト全体のメモリ保護を優先する。
      CPUQuota = "${toString (config.local.cpuBudgetThreads * 100)}%";
      MemoryHigh = "50%";
      MemoryMax = "60%";
    };
    tmpfiles.rules = [ "d ${dataDir}/models 0750 ollama ollama - -" ];
  };

  # Ollamaの出口はインターネットだけ。
  # モデルの取得(`ollama pull`)でregistry.ollama.aiへ繋ぐ。
  # 推論のクライアントはTailscale Serviceからホストの中継を経て繋ぎに来る側なので、
  # 自宅LANやtailnetや他のコンテナへ出る理由は無い。
  #
  # registry.ollama.aiとモデルの実体を置くCloudflare R2はIPv6で届くが、
  # 手で`ollama pull hf.co/...`する時のHugging Faceの配信元(cas-bridge.xethub.hf.co)はIPv4にしか無い。
  # そのためにIPv4も持たせている。
  local.machineEgress.ollama.internet = true;

  # CUDA版もCPU版も`bumpVersion`で版を上げているのでどのキャッシュにも無く、
  # 定期的にビルドしてキャッシュへ載せる。
  # CUDA版はアーキテクチャの指定でもnixpkgsのものと変わっている。
  # 版の上書きを消せばCPU版は公式のキャッシュに戻るので、その時はCPU版を外す。
  local.hotCacheJobs.ollama = package;
}
