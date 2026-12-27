# Home Assistantのモジュール同士が共有する値を宣言するオプション。
{ lib, config, ... }:
{
  options.local.homeAssistant = {
    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      # `services.home-assistant.config.http.server_port`には書けない。
      # Home AssistantはHTTPの設定をYAMLから読まなくなっていて、
      # 画面で変えた値を自分の状態として持つ。
      default = 8123;
      description = ''
        Home AssistantがHTTPで待ち受けるポート。
        上流の既定値と同じで、ここを変えてもHome Assistantの待ち受けは変わらない。
      '';
    };

    url = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "https://${lib.removePrefix "svc:" config.local.tailscaleServe.services.home-assistant.service}.${config.local.tailscale.tailnet}";
      defaultText = lib.literalMD ''
        `tailscaleServe`のService名とtailnetのMagicDNSのsuffixから組み立てたURL。
      '';
      description = ''
        tailnetの端末がHome Assistantを開くURL。
        画面のネットワークの設定の、自宅ネットワークのURLにも同じものを入力する。
        YAMLに書けない理由は`container.nix`の`homeassistant.time_zone`と同じ。
      '';
    };

    lanAddress4 = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # ルータのDHCPが配るのは100番までなので、その外から選んでいる。
      default = "192.168.10.188";
      description = ''
        コンテナが自宅LANで使うIPv4アドレス。
        DHCPに要る`AF_PACKET`を`nixos/container/hardening.nix`が禁止しているので、固定で割り当てる。
      '';
    };

    lanInterface = lib.mkOption {
      type = lib.types.str;
      default = config.local.lan.interface;
      defaultText = lib.literalExpression "config.local.lan.interface";
      description = ''
        コンテナへ自宅LANのmacvlanを渡す元になる、ホスト側のインタフェース名。
        実機の物理NICが無いテストVMでは差し替える。
      '';
    };
  };
}
