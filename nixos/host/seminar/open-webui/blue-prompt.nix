# blue-promptのスキルから生成したワークスペースModelとKnowledgeをOpen WebUIへ登録する。
#
# Open WebUIにはスキルのオンデマンド読み込みが無いため、
# 人格を与えるスキルは内容をシステムプロンプトへ焼き込んだModelとして事前に登録し、
# 事実を引くだけのスキルはModelから参照できるKnowledgeとして登録しておく。
# どちらも他のチャット履歴と同じくOpen WebUIのDBに持つ状態なので、
# Nixで宣言できるのは同期を行うサービスの側だけになる。
{
  lib,
  config,
  inputs,
  ...
}:
let
  url = config.local.openWebui.url;
  # 推論に使う上流モデル。
  # 拒否挙動を除去してあるので、
  # キャラクターの人格を演じるスキルが安全側へ倒れて崩れることが少ない。
  #
  # 汎用のモデルの中から拒否挙動の無いものを選ぶ必要があり、
  # 一覧の並びからは決められないので名前で指す。
  baseModelId = "qwen4-35b-a3b-uncensored-mtp:q4_k_m";
in
{
  imports = [ inputs.blue-prompt.nixosModules.default ];

  # Open WebUIの上流は`nixos/host/seminar/ollama-failover.nix`のCaddyがbulletを優先して選び、
  # 落ちていればseminarのOllamaへフォールバックする。
  # どちらへ繋がってもこのModelが応答できるように、
  # CUDAのホストとCPUで推論するホストの両方に同じ名前のモデルがあることを確かめる。
  # モデルを入れ替えた時に名前を直し忘れても、
  # 評価の時点で気付ける。
  assertions =
    map
      (accelerator: {
        assertion = lib.elem baseModelId config.local.ollama.models.${accelerator}.general;
        message = "blue-promptの上流モデル${baseModelId}がlocal.ollama.models.${accelerator}.generalにありません。";
      })
      [
        "cuda"
        "cpu"
      ];

  blue-prompt.open-webui = {
    enable = true;
    inherit url baseModelId;
    # コンテナのOpen WebUIは`WEBUI_AUTH = "False"`で動いているため、
    # APIキーを渡さなくても書き込みできる。
  };

  systemd.services.blue-prompt-open-webui-sync = {
    # Serviceがadvertiseされる前に同期が走ると名前を引けても接続先が居ない。
    # Serveの登録はRemainAfterExitのoneshotなので、
    # afterで完了まで待てば登録の後に同期が走る。
    requires = [ "tailscale-serve-open-webui.service" ];
    after = [
      "tailscale-serve-open-webui.service"
      # コンテナへの追従は後述。
      "container@open-webui.service"
    ];
    # RAGのプロンプトテンプレートはインスタンス全体の設定としてAPIで書き込まれる。
    # コンテナは`ENABLE_PERSISTENT_CONFIG = "False"`で動いていて、
    # この種の設定はDBへ残らずプロセス内にしか無いため、
    # コンテナが再起動するとOpen WebUI標準の英語のテンプレートへ戻ってしまう。
    # 同期は終わった後もRemainAfterExitでactiveに残るので放っておくと再実行されず、
    # 人格側のModelの話し方が壊れたまま気付かれずに残る。
    # コンテナの起動と停止に追従させて、その度に同期をやり直す。
    #
    # `partOf`ではなく`bindsTo`にするのは、
    # `partOf`がsystemdの明示的なstopやrestartのジョブでしか伝播しないため。
    # コンテナが異常終了して起動し直された場合には、
    # 同期は`active (exited)`のまま残り、
    # `wantedBy`のWantsは既にactiveなユニットを再実行しない。
    # `bindsTo`なら予期しない停止でも同期がinactiveへ落ちて、
    # 次のコンテナ起動で確実に引き込み直される。
    wantedBy = [ "container@open-webui.service" ];
    bindsTo = [ "container@open-webui.service" ];
    serviceConfig = {
      # コンテナの起動が終わった時点では、
      # nspawnがbootしただけで中のOpen WebUIはまだlistenしていない。
      # 上流のヘルス待ちは5秒の試行と2秒の待機を30回で打ち切るため、
      # 猶予は3分半で、
      # 更新の後のDB migrationのように起動に時間がかかる時は待ち切れずに諦める。
      # 1試行が5秒を使い切るのは`tailscale-serve.nix`の中継が接続を再試行するからで、
      # 即座に502を返す設定にするとこの猶予はもっと短くなる。
      #
      # 恒久的に起動できない状態で短い間隔の再試行を繰り返さないよう、
      # nixpkgsの`ollama-model-loader`と同じ指数バックオフを使う。
      Restart = "on-failure";
      RestartSec = "1s";
      RestartMaxDelaySec = "2h";
      RestartSteps = 10;
    };
  };
}
