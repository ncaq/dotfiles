# Home Assistantが状態の履歴を残すデータベースと、残す範囲。
{
  containers.hass = {
    local.postgres = true;
    config.services.home-assistant = {
      # recorderがPostgreSQLへ繋ぐのに使うドライバ。
      # Home Assistantの依存には入っていない。
      extraPackages = ps: [ ps.psycopg2 ];
      config.recorder = {
        # 履歴を既定のSQLiteではなくPostgreSQLに置く。
        # 履歴は増え続けるので、SQLiteでは量が積み重なった時に処理しきれなくなる。
        # データベースは、できるものはPostgreSQLに揃える方針でもある。
        # `postgresql.nix`のコンテナへUnixソケット経由のpeer認証で接続する。
        # sameuserルールに合わせてユーザ名とデータベース名を一致させる。
        db_url = "postgresql://hass@/hass?host=/run/postgresql";
        # 既定の10日では、統計にならないオンオフや在室の履歴と、5分刻みの統計をすぐに遡れなくなる。
        # 1日に十数MBしか増えないので、1年分を残す。
        # 自動で古いものを消して空きを取り戻す`auto_purge`と`auto_repack`は、既定の有効のままにする。
        purge_keep_days = 365;
        exclude.entity_globs = [
          # スマートフォンのアプリが送る通知の件数。
          # 属性に全ての通知の本文が入っているので、件数の履歴のために本文まで残ってしまう。
          # 通知が多いと属性が上限の16KiBを超えて、更新されるたびに警告も出る。
          # 履歴に残さないだけで、今の値は画面や自動化から使える。
          "sensor.*_active_notification_count"
        ];
      };
    };
  };
}
