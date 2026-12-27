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
