# ComfyUI本体を隔離して動かすNixOS Containersの定義。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  # ComfyUIがlistenするポート。
  # ホスト側では`comfyui-proxy.socket`が同じ番号でlistenし、
  # コンテナ内のComfyUIへ転送する。
  port = 8188;
  # CUDAに必要なNVIDIAデバイスノード。
  nvidiaDevices = [
    "/dev/nvidia-modeset"
    "/dev/nvidia-uvm"
    "/dev/nvidia-uvm-tools"
    "/dev/nvidia0"
    "/dev/nvidiactl"
  ];
  dataDir = "/var/lib/comfyui";
in
{
  # コンテナのvethアドレス。
  machineAddresses.comfyui = {
    host6 = "fdf2:a855:5a3f:100::10";
    guest6 = "fdf2:a855:5a3f:100::11";
    # Hugging Faceのモデルの配信元など(下の`local.machineEgress`を参照)。
    # 導いた先はLANの192.168.10.0/24と重複しない範囲になる。
    ipv4 = true;
  };
  # nixpkgsが静的IDに予約している400未満と、
  # 動的割り当てが使う999からの降順領域を避けた任意の値。
  serviceUser.comfyui = {
    uid = 500;
    gid = 500;
  };
  # 外部から取得したモデルやカスタムノードを実行するサービスなので、
  # NixOS Containersに包んで隔離してリスクを減らす。
  containers.comfyui = {
    local = {
      # GPUを触るサービスを常時起動させたくないので、
      # ソケットアクティベーションによるオンデマンド起動にする。
      socketActivation = {
        label = "ComfyUI";
        inherit port;
        # ComfyUIには専用のヘルスチェック用エンドポイントがないのでルートを使う。
        healthPath = "/";
      };
      # モデルやカスタムノードなどのデータはホスト側に永続化する。
      persist = [ dataDir ];
    };
    # CUDAを使うためにNVIDIAデバイスをコンテナへ渡す。
    allowedDevices = map (node: {
      inherit node;
      modifier = "rw";
    }) nvidiaDevices;
    # NVIDIAデバイスノードは0666、ドライバライブラリはworld-readableなので、
    # UIDがマップされないpickでもotherパーミッションでアクセスできる。
    bindMounts =
      lib.genAttrs nvidiaDevices (device: {
        hostPath = device;
        isReadOnly = false;
      })
      // {
        # ドライバのユーザランドライブラリはホストのものを使う。
        # コンテナ内で用意するとホストのカーネルモジュールとバージョンがずれるため。
        "/run/opengl-driver" = {
          hostPath = "/run/opengl-driver";
          isReadOnly = true;
        };
      };
    config = {
      services = {
        comfyui = {
          enable = true;
          # nixpkgsの`comfyui`は既定ではCPU版のtorchで組まれるので、
          # CUDAを有効にしたパッケージセットのものを使う。
          # torchを含む依存は、NixOSのCUDAチームのキャッシュ(`nixos/core/nix-daemon.nix`)から取れる。
          #
          # torchだけをビルド済みの`torch-bin`へ差し替える方法は採らない。
          # torchに依存するパッケージがどのキャッシュにも無いものへ変わり、
          # comfy-kitchenもCUDAなしで組まれて、下の`--use-ck-attention`が使えなくなる。
          package = pkgs.pkgsCuda.comfyui;
          inherit port;
          # ホストからvethを通してIPv6でアクセスするので全インタフェースでlistenする。
          # privateNetworkなのでLANには露出しない。
          # ComfyUIはaiohttpでlistenするので、`::`はIPv6だけを受ける。
          listen = [ "::" ];
          inherit dataDir;
          extraArgs = [
            # モデルの重みをpinned memoryへコピーせず、
            # mmapしたディスク上の重みからGPUへ転送する。
            #
            # ComfyUIはpinned memoryの上限を、
            # `max(ram * 0.40, min(ram * 0.90, ram - 4GiB, ram + ディスクswap - 16GiB))`
            # で決める。
            # この計算はzramを意図的にディスクswapから除外する。
            # pinned memoryはカーネルが回収もswap outもできないので、
            # ホストの他のプロセスやページキャッシュの分が残らない。
            #
            # 動画生成のモデルがWan 2.2だった頃に、実際にanime-videoでOOM killerが発動した。
            # Wan 2.2のhigh/lowが27GiBずつとumt5_xxl_fp16の11GiBで、
            # プロセスのanon-rssは65.0GiBに達していた。
            # cgroupの`MemoryMax`(84.3GiB)には届いていないためそちらでは止まらず、
            # 回収できないinactive_anonを47GiB抱えたままglobal OOMになった。
            #
            # このフラグを付けるとdynamic VRAMのsignatureを持つ層で、
            # `pin_memory`を呼ばずにmmapから直接転送する経路を通るため、
            # 重みのRAM常駐が消える。
            # dynamic VRAMはNVIDIAかつtorch 2.8以上かつ非WSLで自動的に有効になり、
            # このホストは条件を満たす。
            # 重みの供給がディスク速度に律速するようになるが、
            # モデルはNVMe(SN8100)上のNix storeにあるので許容できる。
            #
            # ComfyUIはモデルのあるデバイスが速いNVMeかを自動で判定するが、
            # btrfsのファイルは匿名のデバイス番号を持ちsysfsから辿れないので、
            # 判定できずに無効側へ倒れる。
            # なので明示的に指定する必要がある。
            # ComfyUI 0.45.4で外して測ると、
            # anime-videoを流した後のプロセスのピークRSSが11.3GiBから57.5GiBに増え、
            # 起動直後の1回目も79秒から115秒へ遅くなった。
            "--fast-disk"
            # FP16の行列積で低精度の累積を許可して、LoRAやFP16 fallbackを高速化する。
            # 丸め誤差が増えるため生成結果は変化する可能性がある。
            # ComfyUI 0.45.4で外して測ると、
            # sdxl-standardが7.5秒から8.9秒、anima-standardが12.0秒から13.5秒へ遅くなった。
            "--fast"
            "fp16_accumulation"
            # xformers 0.0.30はBlackwell(sm_120)に対応していないため使わない。
            # comfy-kitchen同梱のINT8 attentionで、
            # 動画生成の大半を占めるattentionを近似計算して高速化する。
            #
            # 自前ビルドのSageAttention 2.2.0から乗り換えた。
            # (h=40, s=32760, d=128)のマイクロベンチではRTX 5090上で、
            # PyTorch SDPAの99.12msに対しSageAttentionが37.65ms、こちらが39.75msで、
            # ガウス乱数入力の相対誤差は前者0.0385に対しこちらが0.0160だった。
            # 5%の速度差と引き換えにCUDAソースビルドを1つ丸ごと減らせる。
            #
            # ComfyUI 0.45.4で外して測ると、
            # qwen-editが41秒から74秒、anime-videoが68秒から121秒へ遅くなった。
            #
            # 利用不可ならComfyUIは黙って別実装へ落ちずに起動時点で終了するので、
            # 気付かないまま遅い実装で動き続けることはない。
            "--use-ck-attention"
          ];
        };
      };
      # コンテナ内のfirewallを開ける。到達できるのはvethを持つホストのみ。
      networking.firewall.allowedTCPPorts = [ port ];
      systemd.services.comfyui = {
        path = with pkgs; [
          ffmpeg-headless
          oxipng
        ];
        # nixpkgsのモジュールは`dataDir`をStateDirectoryにして、モードを`0700`にしている。
        # StateDirectoryのモードは起動ごとにsystemdが強制するため、
        # `local.persist`がホスト側に用意する`0750`と揃えないと、
        # ブート直後とサービスの起動後でモードが変わってしまう。
        serviceConfig.StateDirectoryMode = lib.mkForce "0750";
      };
    };
  };
  # ComfyUIの出口はインターネットだけ。
  # カスタムノードがモデルやタグの辞書を取得するのに要る。
  # 利用者はTailscale Serviceからホストの中継を経て繋ぎに来る側なので、
  # 自宅LANやtailnetや他のコンテナへ出る理由は無い。
  # カスタムノードは任意のPythonコードなので、出口を絞る価値はCIランナと変わらない。
  #
  # Hugging Faceのモデルの配信元のcas-bridge.xethub.hf.coはIPv4にしか無いので、
  # IPv4も持たせている。
  local.machineEgress.comfyui.internet = true;
  # サービスが起動するパッケージを、定期的にビルドしてキャッシュへ載せる。
  # カスタムノードの依存を`extraPackages`で足したPython環境はここにしか無いので、
  # どのキャッシュにも無い。
  # torchなどのCUDAを使う依存は、普段はNixOSのCUDAチームのキャッシュから取るだけで済む。
  # そちらがnixpkgsの更新に追い付いていない間は、ランナがソースからビルドすることになる。
  # モデルはこのパッケージのクロージャに入らないので、ランナで落としてくることはない。
  local.hotCacheJobs.comfyui = config.containers.comfyui.config.services.comfyui.finalPackage;
  systemd = {
    services."container@comfyui".serviceConfig = {
      # OSや他の処理のための分を残したCPU予算を使う。
      CPUQuota = "${toString (config.local.cpuBudgetThreads * 100)}%";
      # VRAMだけでなくシステムRAMも大量に使うことがあり、
      # モデルのロードやオフロードの挙動次第でホスト全体が応答しなくなるため上限を設ける。
      #
      # `--fast-disk`を付ける前は重みがpinned memoryに常駐して、
      # Wan 2.2の動画生成が実測でピーク67.9GiBを正当に必要としていた。
      # 当時`MemoryHigh`をそれより下に置くと、
      # 超過分を回収しようにも回収できるものがないため、
      # プロセスを同期回収に付き合わせ続けて生成が進まなくなった。
      # 実際に50%(46.8GiB)ではGPU使用率が0%のまま、
      # `memory.pressure`のfullが69%に達して停止していた。
      #
      # 現在はMiniMax H3のanime-videoの実測でプロセスのピークRSSが8.9GiBに収まる。
      # cgroupの`memory.peak`は54.1GiBまで伸びるが、
      # その大半はmmapしたモデルファイルのページキャッシュなので、
      # 圧力がかかればカーネルが回収でき、同期回収に張り付くことはない。
      # `memory.peak`は回によって大きく変わり、同じ生成で23.6GiBだった回もある。
      #
      # 下げる余地はあるが下げない。
      # `--fast-disk`はページキャッシュに重みが乗っていることで速度を保つ構造で、
      # 締めるとディスクからの再読み込みが増えて生成が遅くなる。
      # 回収可能なページキャッシュはホスト側が要求すればカーネルが取り返すため、
      # 緩いままでもホストは困らない。
      #
      # ただしこの上限はホスト保護の保証にはならない。
      # 回収できないメモリを抱えた場合は、
      # `MemoryMax`へ達する前にホスト全体のRAMが尽きてglobal OOMになる。
      # pinned memoryが常駐していた頃のOOMが実際にそうだった。
      MemoryHigh = "85%"; # ソフトリミット。これを超えるとメモリを積極的に解放する。
      MemoryMax = "90%"; # ハードリミット。超えたらcgroupの中でOOM killする。
    };
  };
}
