# btrfsは読んだ時にしかチェックサムを照合しないので、
# 滅多に読まないデータの破損に気付けるように定期的に全体を読みます。
# RAID1やDUPのように別のコピーがあれば、その場で修復もされます。
#
# クライアントマシンでは使っている最中に突然重い読み出しが始まるのを避けたいので、
# 常時稼働しているサーバだけで有効にします。
# 対象のファイルシステムと間隔は既定値に任せます。
# 既定では全てのbtrfsをデバイスごとに1回ずつ、月1回scrubします。
{ hardening, ... }:
{
  services.btrfs.autoScrub.enable = true;
  # 上流のモジュールは、対象ごとのscrubを`btrfs-scrub@.service`のインスタンスとして動かします。
  # 設定はテンプレートへ付けます。
  systemd.services."btrfs-scrub@" = {
    # scrubは大きなファイルシステムだと何時間もかかります。
    # 動いている最中に設定を適用してユニットが変更扱いになると、
    # 途中で止められて最初からやり直しになります。
    # タイマーで起動するので、触らなくても次の回は新しい定義で動きます。
    # `switch-to-configuration`はインスタンスを再起動するかを、テンプレートのこの設定で決めます。
    restartIfChanged = false;
    # scrubはカーネルへioctlで依頼して、進捗を`/var/lib/btrfs`のUNIXソケットで受けるだけです。
    # 上流のテンプレートもハードニングを持っているので、そこに無いものだけを足します。
    #
    # 上流は`ProtectHome`を付けていません。
    # 対象をデバイスで指定された時に、
    # そのマウント先が読み取り専用に見えるとscrubできないからです。
    # ここでは対象を既定のマウントポイントのままにしているので付けられます。
    serviceConfig = {
      inherit (hardening.unixSocket)
        PrivateDevices
        PrivateTmp
        ProtectHome
        RestrictNamespaces
        ;
    };
  };
}
