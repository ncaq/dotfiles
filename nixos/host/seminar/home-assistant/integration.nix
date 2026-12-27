/**
  Home Assistantの画面から追加できるようにする統合の一覧。

  使う統合の登録と、アカウントやAPIキーの入力は、画面でする。
  入力したものはHome Assistantが自分の状態として持つ。

  書くと依存が入る。
  依存の無い統合や`default_config`に含まれる統合は、書かなくても追加できるが、
  使うものを一目で見渡せるように書いておく。
*/
_: {
  # コメントには、その統合で何が出来るのかを書く。
  #
  # `google_translate`と`met`と`radio_browser`は初期設定が、
  # `ipp`はプリンタの広告を受けるたびに、Home Assistantが自分から読み込む。
  # 使わなくても依存が無いとエラーになるので消さない。
  containers.hass.config.services.home-assistant.extraComponents = [
    # keep-sorted start
    "alexa_devices" # Amazon Echoに喋らせたり通知を送ったりする
    "anthropic" # Claudeを会話エージェントにする
    "bluetooth" # Bluetoothの機器を見付けて、他の統合から使えるようにする
    "cast" # Google Cast対応の機器で再生して、音量などを操作する
    "discord" # Discordに通知を送る
    "dlna_dmr" # DLNA対応のテレビやスピーカーで動画や音楽を再生する
    "dlna_dms" # DLNAのメディアサーバにある動画や音楽を選べるようにする
    "google" # Googleカレンダーの予定を見て、自動化のきっかけにする
    "google_tasks" # Google ToDoリストを表示して編集する
    "google_translate" # 文字を読み上げる
    "holiday" # 祝日のカレンダーを見る
    "hp_printer" # HPのプリンタのインクの残量や状態を見る
    "ipp" # ネットワークプリンタのインクの残量や状態を見る
    "matter" # Matterの機器と、ハブが中継する赤外線の家電を操作する
    "mcp" # 外部のMCPサーバの道具を会話エージェントに使わせる
    "mcp_server" # Claude Codeなどから機器の状態を読んで操作する
    "met" # 天気予報を見る
    "ollama" # 自宅のGPUで動くモデルを会話エージェントにする
    "ping" # 機器が応答するかどうかと遅延を見る
    "playstation_network" # PlayStationのオンラインの状態や遊んでいるゲームを見る
    "radio_browser" # インターネットラジオを流す
    "roborock" # ロボット掃除機を動かしたり掃除の状態を見たりする
    "smartthings" # SmartThingsに登録した家電などの状態を見て操作する
    "steam_online" # Steamのオンラインの状態や遊んでいるゲームを見る
    "sun" # 日の出と日の入りと太陽の位置を見る
    "switchbot" # SwitchBotの機器をBluetoothで直に操作する
    "switchbot_cloud" # SwitchBotの機器と赤外線の家電をクラウド経由で細かく操作する
    "upnp" # ルータの通信量と外側のIPアドレスを見る
    "wake_on_lan" # ネットワーク越しにPCを起動する
    "workday" # 今日が平日かどうかを見る
    "wyoming" # ローカルで動かす音声認識と読み上げを音声アシスタントに繋ぐ
    # keep-sorted end
  ];
}
