# Home Assistantが状態の履歴をデータベースに残す範囲。
{
  containers.hass.config.services.home-assistant.config.recorder.exclude.entity_globs = [
    # スマートフォンのアプリが送る通知の件数。
    # 属性に全ての通知の本文が入っているので、件数の履歴のために本文まで残ってしまう。
    # 通知が多いと属性が上限の16KiBを超えて、更新されるたびに警告も出る。
    # 履歴に残さないだけで、今の値は画面や自動化から使える。
    "sensor.*_active_notification_count"
  ];
}
