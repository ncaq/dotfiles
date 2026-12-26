{ username, ... }:
{
  # QtやGTKはXft.dpiを起動時に読むので、
  # トレイに常駐するアプリなどのユーザサービスより先に設定されている必要があります。
  # grobiも`Xft.dpi`を設定しますが、
  # モニタの配置を終えた後なので、同時に起動するサービスには間に合いません。
  # `~/.Xresources`はセッションのサービスを起動する前に読み込まれます。
  #
  # 繋ぐモニタが全て4Kのこのホストでだけ、モニタの検出を待たずに決められます。
  home-manager.users.${username}.xresources.properties."Xft.dpi" = 144;
}
