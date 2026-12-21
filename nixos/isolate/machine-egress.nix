/**
  コンテナとmicroVMからの転送を、マシンごとに宣言した宛先だけに絞る。

  NATモジュールは`internalInterfaces`からの転送を無条件に通すので、
  何も書かないとコンテナやmicroVMの中のコードは自宅LANにもtailnetにも他のコンテナにも届く。
  それらの中で動くのはCIが持ち込んだコードやブラウザから渡したURLを開くWeb UIで、
  どれも宛先を信用する理由が無い。

  マシンごとに`local.machineEgress.<name>`で許す宛先を宣言し、
  それ以外は落とす。
  宣言が無いマシンは何も許されない。
  ネットワークを持つコンテナとmicroVMは全て宣言を要求するので、
  新しく足した時に黙って全開のまま動くことも、
  黙って不通のまま動くことも無い。

  # 転送しか見ない

  ここで絞るのはforwardフック、
  つまりコンテナから外(インターネット、LAN、tailnet、他のコンテナ)へ向かう経路だけ。
  ホスト自身のサービス(vethのホスト側アドレスのCaddyなど)へはinputフックで届くので、
  ここでは絞れない。
  そちらは`networking.firewall.extraInputRules`で、
  インタフェースに加えて宛先アドレスも条件にして開ける。
  `networking.firewall.interfaces.<veth>`のようにインタフェースだけで開けると、
  そのマシンからはホストの他のアドレスの同じポートにも届く。
  LANやtailnetのアドレスや、他のマシンのvethのホスト側アドレスがそうで、
  後からそのポートで待ち受けるサービスを足すと、そのまま届くようになる。
  書き方の例は`nixos/host/seminar/caddy.nix`にある。
  ホストからコンテナへの接続はoutputフックで、これも対象外。

  ホスト自身のプロセスの出口をoutputフックで絞るための`local.internetOnlyOutputRules`も、
  落とす範囲を揃えるためにここで定義している。
  このファイルはそれを使わず、
  使う側(`nixos/host/seminar/github-runner/build-egress.nix`や`nixos/host/seminar/nix-gc-root-bullet.nix`)が、
  自分のテーブルで絞りたいプロセスのパケットだけをそのルールへjumpさせる。

  # 独立したテーブルにしている理由

  NixOSのfirewallの`extraForwardRules`ではなく専用のテーブルにしているのは、
  nixos-fwのforward-allowチェインの中での並び順に依存しないため。
  あちらでは`ct status dnat accept`がどのルールよりも先に評価されるので、
  DNATされたポート(forgejoの2222など)への転送はdropを素通りするし、
  NATモジュールの`internalInterfaces`のacceptより前に並ぶことも`mkBefore`の順序に頼ることになる。
  nftablesでは同じフックの全てのベースチェインを通る必要があり、
  どこか1つのチェインでdropされたパケットは他のチェインがacceptしていても落ちる。
  独立したベースチェインに置けば、
  nixos-fwやnixos-natの中身がどう並んでいても必ず評価される。
  priorityを`filter - 1`にしてnixos-fwより先に評価させるのは、
  dropが決まっているパケットに他のチェインの評価を費やさないため。

  送信元アドレスではなくインタフェース名で見るのは、
  コンテナのrootは自分のnetns内で任意の送信元アドレスを名乗れるため。

  # IPv6

  コンテナとmicroVMにはULA(`machine-address4.nix`)が付いていて、
  NATモジュールの`enableIPv6`でmasqueradeされて外へ出る。
  IPv4はIPv4だけのインターネットの宛先へ出るマシンにしか持たせていない。
  IPv4の`private-networks`に当たる集合はIPv6では`private-networks6`で、
  tailnetと他のコンテナを含むULA全体とリンクローカルが入る。

  自宅LANの機器が持つグローバルなIPv6アドレスは、
  IPv4の192.168.0.0/16のような固定の範囲では表せない。
  LANの/64はルータのRAで配られる動的な値で、
  ここへ書き写すと変わった時に静かに穴が開く。
  代わりに経路のnexthopで見分ける。
  インターネット宛の転送はルータのリンクローカルアドレスをnexthopに持ち、
  同じリンクにいるLAN機器宛の転送はその機器自身のアドレスがnexthopになる。
  `rt ip6 nexthop fe80::/10`で前者だけを通せば、
  LANの/64が何であってもLAN機器へは届かない。

  この判定はホストの経路表に前提を置いていて、
  崩れた時は許可側に倒れる。

  - LANの/64がon-linkの経路として載っていること。
    ルータのRAのPrefix InformationでLフラグが立っていれば載る。
    Lフラグが0のRAや、DHCPv6だけでアドレスを得る構成では載らず、
    LAN機器宛もルータのリンクローカルがnexthopになってこのルールを通る。
    前提が崩れたかは`ip -6 route`に`proto ra`の/64があるかで分かる。
  - 自宅LANが1つのセグメントであること。
    IPv4の`192.168.0.0/16`はルータ越しの別セグメントも含めて落とすが、
    IPv6ではルータの先にある別セグメントやルータの別インタフェースのグローバルアドレスは、
    インターネット宛と区別が付かず通る。
    今の自宅LANにそのような宛先は無い。

  ルータ役とLAN役を立てる多ノードのVMテストで振る舞いを固定することは見送った。
  確かめたいのはカーネルの`rt nexthop`がon-linkの宛先で自身を返すことで、
  そのためだけにテストのトポロジを組む費用に見合わない。
  ブートテストはルールの形だけを見る。

  `destinations`で個別に許す宛先は同じホスト上の他のマシンで、
  マシン同士はIPv6で繋ぐのでIPv4の宛先は受け付けない。
*/
{
  lib,
  config,
  localLib,
  ...
}:
let
  cfg = config.local.machineEgress;
  tailscale = config.local.tailscale;

  # 宣言を名前付きのリストにして、インタフェースのパターンごとにまとめる。
  # `interface`にワイルドカードを書いて複数のマシンが同じパターンに一致する時、
  # マシンごとにルールを並べると先のマシンのdropで後のマシンのacceptが届かなくなる。
  # 同じパターンのマシンは同じ方針でなければならない(assertionで検査する)ので、
  # パターンごとに1組だけ出す。
  machines = lib.mapAttrsToList (name: m: m // { inherit name; }) cfg;
  byInterface = lib.groupBy (m: m.interface) machines;
  policyOf = m: {
    inherit (m) internet lan destinations;
  };
  conflictingInterfaces = lib.filterAttrs (
    _: group: lib.length (lib.unique (map policyOf group)) > 1
  ) byInterface;

  # 宣言を要求するマシンの一覧。
  # どのマシンが転送されるパケットを出せるかは、登録した層が`networked`で決めている。
  expected = lib.attrNames (lib.filterAttrs (_: m: m.networked) config.local.machines);
  undeclared = lib.subtractLists (lib.attrNames cfg) expected;
  unknown = lib.subtractLists expected (lib.attrNames cfg);

  # NATモジュールが転送を通すインタフェースの集合。
  # ベースチェインでこの集合からのパケットだけを許可リストへ回すので、
  # 宣言したインタフェースがこの集合に入っていなければ許可リストは評価すらされない。
  internalInterfaces = config.networking.nat.internalInterfaces;
  matchesPattern =
    pattern: ifname:
    if lib.hasSuffix "*" pattern then
      lib.hasPrefix (lib.removeSuffix "*" pattern) ifname
    else
      pattern == ifname;
  uncovered = lib.filter (
    m: !(lib.any (pattern: matchesPattern pattern m.interface) internalInterfaces)
  ) machines;

  # IPv6のルールを、インターネットだけか、インターネットとLANの両方かの2通りにしか書いていない。
  lanWithoutInternet = map (m: m.name) (lib.filter (m: m.lan != null && !m.internet) machines);

  nftSet = list: lib.concatMapStringsSep ", " (x: ''"${x}"'') list;

  # systemd-resolvedのスタブが待ち受けるアドレス。
  # 127.0.0.54は上流へそのまま転送するスタブ。
  resolvedStubs = [
    "127.0.0.53"
    "127.0.0.54"
  ];

  # インタフェースのパターン1つ分のルールの行のリスト。
  renderGroup =
    group:
    let
      names = lib.concatMapStringsSep ", " (m: m.name) group;
      m = lib.head group;
      match = ''iifname "${m.interface}"'';
    in
    map (
      d:
      ''${match} ip6 daddr ${d.address} tcp dport { ${
        lib.concatMapStringsSep ", " toString d.tcpPorts
      } } accept comment "${names}: to ${d.address}"''
    ) m.destinations
    ++ lib.optionals m.internet (
      [ ''${match} ip daddr != @private-networks accept comment "${names}: internet"'' ]
      ++ (
        if m.lan == null then
          [
            ''${match} ip6 daddr != @private-networks6 rt ip6 nexthop fe80::/10 accept comment "${names}: internet (IPv6)"''
          ]
        else
          [
            ''${match} ip daddr ${m.lan} accept comment "${names}: LAN"''
            # nexthopの条件を外すと、同じリンクにいるLANの機器のグローバルなアドレスにも届く。
            ''${match} ip6 daddr != @private-networks6 accept comment "${names}: internet and LAN (IPv6)"''
          ]
      )
    )
    ++ [ ''${match} counter drop comment "${names}: everything else"'' ];
  egressRules = lib.concatMap renderGroup (lib.attrValues byInterface);
in
{
  options.local.privateNetworkSets = lib.mkOption {
    type = lib.types.lines;
    readOnly = true;
    default = ''
      # `internet`で許さない範囲。
      # RFC 1918の各範囲とtailnetのCGNAT空間とリンクローカル。
      # 自宅LANと他のコンテナのアドレスは192.168.0.0/16に含まれる。
      set private-networks {
        type ipv4_addr
        flags interval
        elements = {
          10.0.0.0/8,
          172.16.0.0/12,
          192.168.0.0/16,
          ${tailscale.ipv4Range},
          169.254.0.0/16
        }
      }

      # IPv6で`internet`で許さない範囲。
      # ULA全体(tailnetの${tailscale.ipv6Range}と他のコンテナを含む)とリンクローカル。
      # 自宅LANのグローバルなアドレスはここには書けないので、
      # 許可ルール側でnexthopがルータかどうかを見る。
      set private-networks6 {
        type ipv6_addr
        flags interval
        elements = {
          fc00::/7,
          fe80::/10
        }
      }
    '';
    description = ''
      インターネットではない宛先の範囲を表す、nftablesの集合の定義。
      `private-networks`と`private-networks6`の2つで、テーブルの中にそのまま書く。
      信用しないコードの出口を絞る他のテーブルが、同じ範囲を使うために読む。
    '';
  };

  # ホスト自身のプロセスが出すパケットを、outputのフックでインターネットだけに絞るルール。
  #
  # 落とす範囲は`local.machineEgress`の`internet`と同じで、
  # 自宅LANのグローバルなIPv6アドレスをnexthopで見分けるのも同じ。
  # 加えて、転送では要らなかった以下の宛先を落とす。
  # 転送のフックには元々現れないが、ホスト自身が出すパケットでは届いてしまう。
  #
  # - ホスト自身のアドレス。
  #   loopbackもvethのホスト側アドレスも、ホストのグローバルなアドレスもここに入る
  # - ブロードキャストとマルチキャスト。
  #   ルータを越えずに自宅LANのセグメントへ届くので、
  #   mDNSやSSDPで自宅LANの機器へ話しかけられる
  #
  # systemd-resolvedのスタブだけは通す。
  # 名前解決はスタブへの問い合わせになるためで、
  # スタブは`/etc/hosts`の内部の名前も答えるが、その先へは繋げない。
  # 使うホストではsystemd-resolvedが要るので、読む側のassertionで確かめる。
  #
  # 抽象名前空間のUNIXドメインソケットへの接続は、nftablesでは止められない。
  # 抽象名前空間のソケットはファイルシステムではなくネットワーク名前空間に属するので、
  # ホストのネットワーク名前空間で動くプロセスからは見える。
  # 読む側はその前提を自分のコメントに書く。
  options.local.internetOnlyOutputRules = lib.mkOption {
    type = lib.types.lines;
    readOnly = true;
    default = ''
      ip daddr { ${lib.concatStringsSep ", " resolvedStubs} } meta l4proto { tcp, udp } th dport 53 accept comment "systemd-resolved stub"
      fib daddr type { local, broadcast, multicast } counter drop comment "host itself, broadcast and multicast"
      ip daddr @private-networks counter drop comment "private networks"
      ip6 daddr @private-networks6 counter drop comment "private networks (IPv6)"
      meta nfproto ipv6 rt ip6 nexthop != fe80::/10 counter drop comment "LAN (IPv6)"
      accept comment "internet"
    '';
    description = ''
      ホスト自身のプロセスの出口をインターネットだけに絞る、nftablesのチェインの中身。
      `local.privateNetworkSets`の集合を使うので、同じテーブルにそれも書く。
      outputのフックで絞りたいプロセスのパケットだけを、このルールのチェインへjumpさせる。
    '';
  };

  options.local.machineEgress = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          options = {
            interface = lib.mkOption {
              type = lib.types.str;
              default =
                let
                  derived = config.local.machines.${name}.interface or null;
                in
                if derived != null then
                  derived
                else
                  throw "local.machineEgress.${name}: マシンの種類からインタフェースを導けないので`interface`を明示してください";
              defaultText = lib.literalMD "同じ名前のマシンの`local.machines.<name>.interface`";
              description = ''
                このマシンからのパケットが入ってくるホスト側のインタフェース名。
                nftablesの`iifname`に渡すので末尾の`*`でワイルドカードにできる。
                コンテナはvethの名前が既定で導けるが、
                microVMはTAPの名前を`microvm.vms.<name>.config.microvm.interfaces`で決めているので、
                そちらと同じ値を明示する。
              '';
            };
            internet = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                プライベートでないIPv4アドレスと、
                ルータ越しにしか届かないIPv6アドレスへの転送を許すか。
                自宅LAN、tailnet、他のコンテナ、リンクローカルは含まない。
                名前解決もこの経路を使う。
                コンテナのsystemd-resolvedはDNSサーバを教わらないのでフォールバックの公開DNSへ問い合わせるため、
                これを許さないマシンは名前を引けない。
              '';
            };
            lan = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "192.168.10.0/24";
              description = ''
                自宅LANへの転送も許す時の、自宅LANのIPv4サブネット。
                `null`なら許さない。
                IPv4ではこのサブネットへの転送を許す。
                IPv6では、`internet`がnexthopで除いている、
                同じリンクにいる機器のグローバルなアドレスへの転送も許す。
                LANのIPv6のプレフィックスは動的なので、IPv6の側は範囲を書かずに条件を外すだけになる。
                `internet`と一緒にしか使えない。
                tailnetと他のコンテナとリンクローカルは、これを書いても許さない。

                持ち込まれたコードではなく自分で操作する環境のためのもの。
                中のtailscaledが、同じLANのホストと中継を介さずに直接繋ぐのにも要る。
              '';
            };
            destinations = lib.mkOption {
              type = lib.types.listOf (
                lib.types.submodule {
                  options = {
                    address = lib.mkOption {
                      # IPv4アドレスや読めないアドレスを書くと評価で止める。
                      # nftablesの`ip6 daddr`に渡すので、
                      # 通してしまうとルールセットの検査で初めて失敗する。
                      # プレフィックス長は許すと範囲で許せてしまうので受け付けない。
                      type = localLib.ipv6AddressType;
                      description = "許す宛先のIPv6アドレス。他のマシンのゲスト側アドレスなど。";
                    };
                    tcpPorts = lib.mkOption {
                      type = lib.types.nonEmptyListOf lib.types.port;
                      description = "その宛先で許すTCPポート。";
                    };
                  };
                }
              );
              default = [ ];
              description = ''
                `internet`の範囲外で個別に許す宛先。
                同じホスト上の他のマシンへ繋ぐ時に使う。
              '';
            };
          };
        }
      )
    );
    default = { };
    description = ''
      コンテナとmicroVMからの転送の許可リスト。
      属性名はコンテナ名かmicroVM名で、書いていない宛先への転送は落ちる。
      ネットワークを持つコンテナとmicroVMは全てここに書く必要がある。
    '';
  };

  config = {
    # 宣言が1つも無いホストでもコンテナがあれば検査は走らせる。
    # テーブルの生成だけを宣言の有無で切ると、
    # 宣言を全て消した時に検査ごと消えて全開のまま通ってしまう。
    networking.nftables.tables.machine-egress = lib.mkIf (cfg != { }) {
      family = "inet";
      content = ''
        ${config.local.privateNetworkSets}
        chain forward {
          type filter hook forward priority filter - 1; policy accept;
          iifname { ${nftSet (lib.unique internalInterfaces)} } jump egress
        }

        chain egress {
          # 許した接続の続きと、LANからDNATされてコンテナへ届いた接続の戻りを通す。
          ct state { established, related } accept

          ${lib.concatStringsSep "\n  " egressRules}

          counter drop comment "undeclared machine"
        }
      '';
    };

    assertions = [
      {
        assertion = undeclared == [ ];
        message = "local.machineEgress: ネットワークを持つコンテナとmicroVMは全て出口の方針を宣言する必要があります。未宣言: ${lib.concatStringsSep ", " undeclared}";
      }
      {
        assertion = unknown == [ ];
        message = "local.machineEgress: 存在しないマシンが宣言されています: ${lib.concatStringsSep ", " unknown}";
      }
      {
        assertion = conflictingInterfaces == { };
        message = "local.machineEgress: 同じインタフェースのパターンに一致するマシンの方針が食い違っています: ${
          lib.concatStringsSep "; " (
            lib.mapAttrsToList (
              iface: group: "${iface} (${lib.concatMapStringsSep ", " (m: m.name) group})"
            ) conflictingInterfaces
          )
        }";
      }
      {
        assertion = lanWithoutInternet == [ ];
        message = "local.machineEgress: `lan`は`internet`と一緒にしか使えません: ${lib.concatStringsSep ", " lanWithoutInternet}";
      }
      {
        assertion = uncovered == [ ];
        message = "local.machineEgress: networking.nat.internalInterfacesに含まれないインタフェースは許可リストが評価されません: ${
          lib.concatMapStringsSep ", " (m: "${m.name} (${m.interface})") uncovered
        }";
      }
    ];
  };
}
