# Home Assistantのモジュール同士が共有する値を宣言するオプション。
{
  lib,
  config,
  localLib,
  ...
}:
{
  options.local.homeAssistant = {
    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      default = 8123;
      description = "Home AssistantがHTTPで待ち受けるポート。";
    };

    hostName = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "home-assistant.ncaq.net";
      description = "Cloudflare TunnelでHome Assistantを公開するホスト名。";
    };

    lanAddress4 = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # ルータのDHCPが配るのは100番までなので、その外から選んでいる。
      default = "192.168.10.188";
      description = ''
        コンテナが自宅LANで使うIPv4アドレス。
        Home Assistantは起動した時に持っていたアドレスでだけmDNSを待ち受けるので、
        DHCPで後から付いたり変わったりしないように、固定で割り当てる。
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

    guestLanInterface = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = localLib.nspawnIfname "mv-${config.local.homeAssistant.lanInterface}";
      defaultText = lib.literalMD "`lanInterface`から導いた名前。15文字に収まらない名前はnspawnが縮めた後の名前";
      description = "nspawnがコンテナの中の自宅LANのmacvlanに付けるインタフェース名。";
    };
  };
}
