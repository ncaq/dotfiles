# Ollamaを動かすNixOS Containerの定義。
{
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
  # Ollamaは常にunstableから取る。
  # 新しいモデルは動かすのに新しい版のOllamaを要求することが多く、
  # stableに届くのを待つとモデルの公開に追従できない。
  # 今使っているモデルがstableの版で動くようになっても、stableには戻さない。
  # サービスもホストのCLI(`client.nix`)もGGUFの登録(`gguf-model-loader.nix`)も、
  # ここで選んだパッケージを`services.ollama.package`から参照する。
  # CUDA版はアーキテクチャを絞らずnixpkgsのものそのままにして、
  # CUDAチームのキャッシュ(`nixos/core/nix-daemon.nix`)から取る。
  package = if enableCuda then pkgs-unstable.ollama-cuda else pkgs-unstable.ollama-cpu;
in
{
  # コンテナのvethのアドレス。
  # bulletとseminarで同じ値を使う。
  # seminarでは`nixos/host/seminar/machine-mapping.nix`の割り当てと重ならない値にしている。
  machineAddresses.ollama = {
    host6 = "fdf2:a855:5a3f:100::20";
    guest6 = "fdf2:a855:5a3f:100::21";
  };

  # DynamicUserにはせずIDを固定する。
  # コンテナの中のGGUFの登録(`gguf-model-loader.nix`)が、
  # Ollama本体と同じユーザでデータ領域にマーカを書く。
  serviceUser.ollama = {
    uid = 501;
    gid = 501;
  };

  users.users.${username}.extraGroups = [ "ollama" ];

  containers.ollama = {
    local = {
      socketActivation = {
        label = "Ollama";
        inherit port;
        healthPath = "/api/tags";
      };
      persist = [ dataDir ];
      nvidia = enableCuda;
    };
    config =
      { lib, ... }:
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
              # 対話に使うQwen4は約26GiBあり、
              # 翻訳の8Bは重みだけで約5GiBあるので、
              # 重みの大きさから見積もると2つ載るとコンテナのMemoryHigh(全体の50%で約31GiB)を超える。
              # nspawnの中では`/sys/fs/cgroup/memory.max`が`max`に見えるので、
              # Ollamaはcgroupの上限を知らず自分では入れ替えない。
              # GPUのホストはVRAMの見積もりで入れ替えるので要らない。
              OLLAMA_MAX_LOADED_MODELS = "1";
            };
          };
        };
        systemd.services = {
          ollama.serviceConfig = {
            # nixpkgsのOllamaモジュールは固定ユーザを指定してもDynamicUserを有効にするため、
            # bind mountしたStateDirectoryを固定ユーザで扱えるように上書きする。
            DynamicUser = lib.mkForce false;
            # `local.persist`がホスト側に用意する`0750`と揃える(`nixos/container/template.nix`)。
            StateDirectoryMode = "0750";
          };
          # nixpkgsのモジュールは取得するモデルが無い時はこのサービスを定義しない。
          # その時にこちらの上書きだけを入れると、`ExecStart`の無い壊れたユニットが残る。
          ollama-model-loader = lib.mkIf (config.local.ollama.loadModels != [ ]) {
            # OllamaのAPIへ`ollama pull`を頼むだけなので、ネットワーク通信の他は閉じる。
            # データ領域には触らないので、nixpkgsの既定のDynamicUserのまま動かす。
            serviceConfig = hardening.network;
          };
        };
      };
  };

  systemd = {
    services."container@ollama".serviceConfig = {
      CPUQuota = "${toString (config.local.cpuBudgetThreads * 100)}%";
      # CPU推論のホストではメモリを大量に使うため、
      # 推論の速度よりホスト全体のメモリ保護を優先する。
      MemoryHigh = "50%";
      MemoryMax = "60%";
    };
    tmpfiles.rules = [ "d ${dataDir}/models 0750 ollama ollama - -" ];
  };

  # Ollamaの出口はインターネットだけ。
  # モデルの取得(`ollama pull`)でregistry.ollama.aiへ繋ぐ。
  # 推論のクライアントはTailscale Serviceからホストの中継を経て繋ぎに来る側なので、
  # 自宅LANやtailnetや他のコンテナへ出る理由は無い。
  local.machineEgress.ollama.internet = true;
}
