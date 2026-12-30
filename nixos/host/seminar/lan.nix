{ lib, config, ... }:
{
  # 自宅LANの情報。
  # NetworkManagerにDHCPで任せているので`networking.interfaces`には宣言が無く、
  # NixOSのoptionからインタフェース名を引く手段が無い。
  # LANにだけ開けたいfirewallやサービスのbind先が各所で同じ文字列を繰り返さないように、
  # ここを単一の出典にする。
  options.local.lan = {
    # LANのインタフェースにはグローバルIPv6アドレスも付いている。
    # IPv4はルータのNATの内側なので外から届かないが、
    # IPv6はルータのフィルタに頼らない限り、インタフェースだけの許可ではインターネットからも届く。
    # LANにだけ開ける時は、送信元を`ipv4Subnet`とリンクローカルIPv6(`fe80::/10`)に絞る。
    interface = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "lan0";
      description = ''
        自宅LANに繋がる物理NICのインタフェース名。
        下の`.link`がこの名前を付ける。
      '';
    };
    ipv4Subnet = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "192.168.10.0/24";
      description = ''
        自宅LANのIPv4サブネット。
        ルータのDHCPが配る範囲で、`interface`にはこの範囲のアドレスが付く。
      '';
    };
    gateway4 = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "192.168.10.1";
      description = "自宅LANのルータのIPv4アドレス。";
    };
  };

  # systemdが既定で付ける名前はPCIのバス番号に由来する。
  # バス番号は、GPUやNVMe SSDを足したり外したりするだけで、NICに触らなくても変わる。
  # 名前が変わるとfirewallの許可やコンテナのmacvlanが存在しないインタフェースを指すので、
  # NICのMACアドレスで見分けて固定の名前を付ける。
  #
  # `.link`はudevが読むので、systemd-networkdの管理下に無いNICにも効く。
  # 最初に一致した1つだけが適用されるので、
  # systemdの`99-default.link`より前に並ぶ名前にする。
  config.systemd.network.links."10-lan" = {
    # オンボード有線NICのMACアドレス。
    # このNICを親にするインタフェースが同じMACアドレスを名乗っても一致しないように、
    # 現在のアドレスではなくハードウェアに焼かれたアドレスと比べる。
    matchConfig.PermanentMACAddress = "9c:6b:00:17:28:ee";
    linkConfig = {
      Name = config.local.lan.interface;
      # `99-default.link`が適用されなくなるので、
      # PCIのバス番号などに由来する名前でも引けるように、同じ値を書く。
      AlternativeNamesPolicy = "database onboard slot path mac";
    };
  };
}
