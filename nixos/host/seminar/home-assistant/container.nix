/**
  Home Assistantを動かすNixOS Containerの定義。

  SwitchBotの機器をHome Assistantから扱う。
  センサーやボットはBluetoothで直に繋ぎ(`bluetooth.nix`)、
  赤外線の家電はクラウドを経由して操作する(`switchbot-remote.nix`)。
  ハブのボタンが押されたことはMatterで受け取る(`matter.nix`)。
*/
{ config, ... }:
let
  addr = config.machineAddresses.hass;
  inherit (config.local.homeAssistant) port;
  configDir = "/var/lib/hass";
in
{
  # 天気予報やSwitchBotのクラウドのAPIなどにIPv6で繋ぐ。
  # 自宅LANの機器へは`matter.nix`のmacvlanから、ここを通らずに直に繋がる。
  # IPv4ではインターネットへもそちらから出る(`lan-ipv4.nix`)。
  local.machineEgress.hass.internet = true;

  # コンテナの名前は、nixpkgsのモジュールが使うユーザ名に合わせる。
  # `local.persist`は残すディレクトリをコンテナと同じ名前のユーザの所有にする。
  containers.hass = {
    local.persist = [ configDir ];
    config = {
      services.home-assistant = {
        enable = true;
        inherit configDir;
        config = {
          default_config = { };
          # nixpkgsのモジュールはコンテナのタイムゾーンを既定で書く。
          # `homeassistant`の項目を1つでもYAMLに書くと、
          # 自宅の位置や名前や単位も含めた基本の設定が全て画面から変えられなくなる。
          # 自宅の位置は公開のリポジトリに書けないので、画面に任せる。
          # 書けるものは`core-config.nix`と`network.nix`が`.storage`のファイルへ書き込む。
          homeassistant.time_zone = null;
          # Lovelaceはダッシュボードの内部での名前で、`resources`は追加のカードのファイルの一覧。
          # nixpkgsのモジュールは、カードを1つも足していなくても空の一覧を書く。
          # 一覧は画面で管理しているので、YAMLにもあると起動のたびに警告が出る。
          lovelace.resources = null;
          # 画面で作るオートメーションとシーンとスクリプトの置き場所。
          # `configuration.yaml`はNixが生成するので、画面が書く先は別のファイルに分けて読み込む。
          "automation ui" = "!include automations.yaml";
          "scene ui" = "!include scenes.yaml";
          "script ui" = "!include scripts.yaml";
        };
      };

      # `!include`の先のファイルが無いと、Home Assistantは設定の読み込みに失敗する。
      systemd.tmpfiles.rules = map (file: "f ${configDir}/${file} 0600 hass hass -") [
        "automations.yaml"
        "scenes.yaml"
        "scripts.yaml"
      ];

      # nixpkgsのモジュールは`configDir`をホームディレクトリとして作る。
      # 有効化のたびに既定の`0700`へ戻されないように、`local.persist`が用意する`0750`と揃える。
      users.users.hass.homeMode = "0750";

      # Home Assistantは全てのアドレスで待ち受けるので、
      # ホストのcloudflaredからの接続だけを許可して、自宅LANには開けない。
      # `matter.nix`のmacvlanで自宅LANにも直に繋がるので、
      # ホストのアドレスを名乗るLANの機器を受け入れないように、ホストとのvethに限る。
      networking.firewall.extraInputRules = ''
        iifname "eth0" ip6 saddr ${addr.host6} tcp dport ${toString port} accept comment "Home Assistant from the host"
      '';
    };
  };
}
