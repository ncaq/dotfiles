{
  services.tailscale = {
    # Exit Nodeとして動作するためにサーバでもクライアントでもある設定にする。
    useRoutingFeatures = "both";
    openFirewall = true;
  };
}
