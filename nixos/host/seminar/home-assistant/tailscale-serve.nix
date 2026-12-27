# Home AssistantをTailscale Serviceとしてtailnet内に公開する。
{ lib, config, ... }:
let
  addr = config.machineAddresses.hass;
  inherit (config.local.homeAssistant) port;
in
{
  local.tailscaleServe.services.home-assistant = {
    service = "svc:home-assistant";
    label = "Home Assistant";
    inherit port;
  };

  # コンテナへServeから直接転送せずにホストのCaddyで中継して、`X-Forwarded-For`を取り除く。
  #
  # Home Assistantは、信頼するプロキシを設定しない限り、このヘッダの付いた要求を400で拒否する。
  # HTTPの設定は画面で変えるものになっていて、
  # YAMLに書いたものは最初の1回だけ仮の設定として取り込まれ、
  # 5分以内に画面で承認しないと取り消されて、その後は読まれない。
  # 承認した後の状態のファイルを先に置いておくこともできるが、
  # 形式は公開されていない内部のもので、合わなくなるとHTTPの待ち受けごと失敗する。
  # 取り除けば、Home Assistantは既定の設定のままで受け付ける。
  #
  # 引き換えに、Home Assistantからは全ての接続元がホストに見える。
  # 繋いでくるのはtailnetの自分の端末だけなので、接続元で区別する必要は無い。
  #
  # `Host`には、端末が繋いでいるHTTPSのポートを明示する。
  # TLSはTailscale Serveが解くので、Home Assistantから見えるのは平文のHTTPの要求で、
  # `X-Forwarded-Proto`も、信頼するプロキシを設定しない限り読まれない。
  # ポートが書かれていないと80番への要求と見なされて、画面で設定した自宅ネットワークのURLと一致しない。
  # 一致しない間は、OAuthの入口を相対URLで答えるので、
  # MCPのクライアント(`home/core/mcp.nix`)がログインする先を見付けられない。
  #
  # ホスト名なしのアドレスにする理由は`nixos/core/tailscale-serve.nix`のリダイレクタと同じ。
  services.caddy.virtualHosts.":${toString port}".extraConfig = ''
    bind [::1]
    reverse_proxy http://[${addr.guest6}]:${toString port} {
      header_up -X-Forwarded-For
      header_up Host ${lib.removePrefix "https://" config.local.homeAssistant.url}:443
    }
  '';
}
