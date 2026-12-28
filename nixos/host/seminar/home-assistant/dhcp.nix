/**
  Home Assistantに、自宅LANに流れるDHCPの要求から機器を見付けさせる。

  `default_config`に含まれる`dhcp`の統合は、
  機器がLANに繋がる時にブロードキャストする要求を`AF_PACKET`のソケットで読み、
  名前とMACアドレスから、対応する統合を画面で提案する。
  使えなくてもHome Assistantはエラーを出さずに、何も見付けないまま動く。

  Home Assistantが乗っ取られると、
  自宅LANの他の機器を名乗るパケットまで送られるようになる。
  ホストとのvethの先は`local.machineEgress`がホストの側で絞るので、
  tailnetや他のコンテナへ届くようにはならない。
*/
_: {
  # コンテナの全体に許すことになるが、ソケットを作るには`CAP_NET_RAW`も要る。
  # LANの機器と直に話すもう片方のmatterjs-serverは、
  # nixpkgsのモジュールがcapabilityを全て外しているので作れない。
  # Home Assistantには`bluetooth.nix`が`CAP_NET_RAW`だけを残している。
  #
  # コンテナの中のsystemd-networkdも、既定で有効なLLDPの受信に使う。
  # 開けないと`matter.nix`のLANのインタフェースの設定の全体が失敗するので、
  # これを消す時は、そこで`LLDP`も切る。
  systemd.services."container@hass".serviceConfig.RestrictAddressFamilies = [ "AF_PACKET" ];
}
