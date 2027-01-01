# Open WebUIをTailscale Serviceとしてtailnet内に公開する。
#
# 公開するホストはseminarだけなのでService名にホスト名は入れない。
# 推論先の切り替えはOpen WebUIより後ろ(`nixos/host/seminar/ollama-failover.nix`)で行うため、
# 利用者から見えるURLはbulletの電源状態によらず変わらない。
{ config, ... }:
let
  addr = config.machineAddresses.open-webui;
  port = config.containers.open-webui.config.services.open-webui.port;
in
{
  local.tailscaleServe.services.open-webui = {
    service = "svc:open-webui";
    label = "Open WebUI";
    inherit port;
  };

  # privateNetworkのコンテナへは、Serveから直接転送せずにホストのCaddyで中継する。
  # 中継のCaddyは、中のOpen WebUIがlistenするまでの接続を再試行して吸収する。
  # Caddyはリダイレクタのためにこのホストで動いていて、
  # `nixos/host/seminar/ollama-failover.nix`でもコンテナとの間に立っているので、
  # 中継を1つ挟んでも増える部品は無い。
  #
  # `nixos/core/tailscale-serve.nix`のリダイレクタと同じく、ホスト名なしのアドレスにしてHTTPだけで待ち受ける。
  #
  # Caddyの`reverse_proxy`はWebSocketのUpgradeをそのまま通し、
  # `text/event-stream`を検出するとバッファリングも無効にするため、
  # チャットのストリーミング表示のための追加設定は要らない。
  services.caddy.virtualHosts.":${toString port}".extraConfig = ''
    bind [::1]
    reverse_proxy http://[${addr.guest6}]:${toString port} {
      # コンテナのnspawnがbootを終えた時点では、
      # 中のOpen WebUIはまだlistenしていないので接続は拒否される。
      # 既定ではそれをそのまま502として返すため、
      # 起動を待ちたい`blue-prompt.nix`の同期は1試行を0秒で使い潰してしまう。
      # 接続できるまで再試行させて、1試行で待てる時間を延ばす。
      # 再試行が起きるのは転送先が居ない時だけなので定常状態のコストは無い。
      lb_try_duration 5s
      lb_try_interval 500ms
    }
  '';
}
