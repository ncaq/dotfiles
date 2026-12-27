/**
  Home Assistantを動かすNixOS Containerの定義。

  SwitchBotの機器をHome Assistantから扱う。
  センサーやボットはBluetoothで直に繋ぎ(`bluetooth.nix`)、
  ハブが中継する赤外線の家電はMatterブリッジとして取り込む(`matter.nix`)。
*/
{ config, ... }:
let
  addr = config.machineAddresses.hass;
  inherit (config.local.homeAssistant) port;
  configDir = "/var/lib/hass";
in
{
  local.machineEgress.hass = {
    # 天気予報やSwitchBotのクラウドのAPIなどに繋ぐ。
    internet = true;
    # 自宅LANのIPv4の機器に繋ぐ。
    # Home Assistantの統合には、IPv6でも届く機器にIPv4で繋ぐものが多い。
    # IPv6では`matter.nix`のmacvlanから、ここを通らずに直に繋がる。
    # macvlanにIPv4のアドレスを持たせないのは、
    # DHCPに要る`AF_PACKET`を`nixos/container/hardening.nix`が禁止しているため。
    lan = config.local.lan.ipv4Subnet;
  };

  # コンテナの名前は、nixpkgsのモジュールが使うユーザ名に合わせる。
  # `local.persist`は残すディレクトリをコンテナと同じ名前のユーザの所有にする。
  containers.hass = {
    local.persist = [ configDir ];
    config = {
      services.home-assistant = {
        enable = true;
        inherit configDir;
        # 設定に書いた統合の依存は自動で入るので、
        # 画面から追加する統合のうち、依存の要るものだけを書く。
        extraComponents = [
          # 初期設定が自動で追加する天気予報。
          "met"
          # 既定の構成が画面に出す、文字の読み上げとラジオ。
          # 依存が無いと初期設定の時にエラーになる。
          "google_translate"
          "radio_browser"
          # Matterブリッジではオンとオフしかできない家電を、細かく操作する時に使う。
          "switchbot_cloud"
          # HPのプリンタのインクの残量や状態。
          "hp_printer"
          # ロボット掃除機。
          # 登録はRoborockのアカウントでするが、操作はLANで直に繋ぐ。
          "roborock"
        ];
        config = {
          default_config = { };
          # nixpkgsのモジュールはコンテナのタイムゾーンを既定で書く。
          # `homeassistant`の項目を1つでもYAMLに書くと、
          # 自宅の位置や名前や単位も含めた基本の設定が全て画面から変えられなくなる。
          # 自宅の位置は公開のリポジトリに書けないので、基本の設定は全て画面に任せる。
          homeassistant.time_zone = null;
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
      # ホストのCaddy(`tailscale-serve.nix`)からの接続だけを許可して、自宅LANには開けない。
      # `matter.nix`のmacvlanで自宅LANにも直に繋がるので、
      # ホストのアドレスを名乗るLANの機器を受け入れないように、ホストとのvethに限る。
      networking.firewall.extraInputRules = ''
        iifname "eth0" ip6 saddr ${addr.host6} tcp dport ${toString port} accept comment "Home Assistant from the host"
      '';
    };
  };
}
