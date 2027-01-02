# `template.nix`が宣言から導く設定を確かめる。
#
# 実機のコンテナは全て正しく宣言しているので、
# 条件を取り違えたりフィルタを書き換えたりして導き方が崩れても、
# 評価は通ったまま気付けないことがある。
{ lib }:
let
  stub = {
    options = {
      # `template.nix`がホストへ入れる設定を受けるだけ。
      users = lib.mkOption {
        type = lib.types.anything;
        default = { };
      };
      # `postStart`だけは実機と同じ型で持つ。
      # `anything`のままだと文字列の定義を2つ合成できず、
      # nixpkgsの定義を`mkForce`で上書きしていることを確かめられない。
      systemd = lib.mkOption {
        type = lib.types.submodule {
          freeformType = lib.types.attrsOf lib.types.anything;
          options.services = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule {
                freeformType = lib.types.attrsOf lib.types.anything;
                options.postStart = lib.mkOption {
                  type = lib.types.lines;
                  default = "";
                };
              }
            );
            default = { };
          };
        };
        default = { };
      };
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.anything;
        default = [ ];
      };
      system.stateVersion = lib.mkOption {
        type = lib.types.str;
        default = "26.11";
      };
      time.timeZone = lib.mkOption {
        type = lib.types.str;
        default = "Asia/Tokyo";
      };
      # `nixos/isolate/machine-mapping.nix`のうち、読むものだけ。
      machineAddresses = lib.mkOption {
        type = lib.types.attrsOf (lib.types.attrsOf (lib.types.nullOr lib.types.str));
        default = { };
      };
      serviceUser = lib.mkOption {
        type = lib.types.attrsOf (lib.types.attrsOf lib.types.int);
        default = { };
      };
      # `nixos-containers.nix`のうち、読むものと書くものだけ。
      containers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              autoStart = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
              ephemeral = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
              privateNetwork = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
              privateUsers = lib.mkOption {
                type = lib.types.str;
                default = "no";
              };
              hostAddress = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              hostAddress6 = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              localAddress = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              localAddress6 = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              hostBridge = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
              extraVeths = lib.mkOption {
                type = lib.types.attrsOf lib.types.anything;
                default = { };
              };
              forwardPorts = lib.mkOption {
                type = lib.types.listOf lib.types.anything;
                default = [ ];
              };
              extraFlags = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
              };
              bindMounts = lib.mkOption {
                type = lib.types.attrsOf lib.types.anything;
                default = { };
              };
              config = lib.mkOption {
                type = lib.types.anything;
                default = { };
              };
              flake = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
            };
          }
        );
        default = { };
      };
    };
    # コンテナへ渡すだけなので中身は見ない。
    config._module.args.pkgs = { };
  };

  evaluate =
    declarations:
    (lib.evalModules {
      modules = [
        ./template.nix
        # `template.nix`が受け取る`machineGetaddrinfoLabel`を渡す。
        ../core/machine-getaddrinfo-label.nix
        stub
        declarations
      ];
    }).config;

  # nixpkgsのコンテナのモジュールが定義する`postStart`に見立てたもの。
  upstreamPostStart = "ip addr add 192.0.2.1 dev ve-$INSTANCE";
  evaluated = evaluate {
    systemd.services = lib.genAttrs [ "container@pick" "container@bridged" ] (_: {
      postStart = upstreamPostStart;
    });
    machineAddresses.pick = {
      host6 = "fdf2:a855:5a3f:100::10";
      guest6 = "fdf2:a855:5a3f:100::11";
      host4 = null;
      guest4 = null;
    };
    serviceUser = {
      pick = {
        uid = 600;
        gid = 601;
      };
      identity = {
        uid = 602;
        gid = 603;
      };
    };
    containers = {
      # 既定の`pick`のままで、アドレスを持つ。
      pick.local = {
        persist = [ "/var/lib/pick" ];
        idmapBindMounts."/run/pick-shared".hostPath = "/run/shared/pick";
      };
      # `identity`で、アドレスを持たない。
      identity = {
        privateUsers = "identity";
        local = {
          persist = [ "/var/lib/identity" ];
          idmapBindMounts."/run/identity-shared".hostPath = "/run/shared/identity";
        };
      };
      # 何も宣言しない。
      plain = { };
      # `machineAddresses`を使わずに、プレフィックス長を付けたアドレスを直に書く。
      # 名前が15文字を超えるので、vethの主名は縮められる。
      prefixed-address = {
        hostAddress = "192.168.100.10/24";
        localAddress = "192.168.100.11/24";
      };
      # IPv6とIPv4の両方を持ち、IPv6にはプレフィックス長を付ける。
      dual-stack = {
        hostAddress6 = "fd00::1/64";
        localAddress6 = "fd00::2/64";
        hostAddress = "192.168.100.50";
        localAddress = "192.168.100.51";
      };
      # ブリッジに繋ぐので、vethはアドレスを持たない。
      # `postStart`を空にしないので、`extraVeths`を持っても表明は落ちない。
      bridged = {
        hostBridge = "br0";
        localAddress = "192.168.100.21/24";
        extraVeths.side = { };
      };
      # ホストのネットワークをそのまま使うので、アドレスを書いてもvethは作られない。
      shared-network = {
        privateNetwork = false;
        localAddress = "192.168.100.41";
      };
    };
  };
  # ホスト側のvethを設定するコンテナが`extraVeths`を持つ。
  withExtraVeths = evaluate {
    containers.extra = {
      localAddress = "192.168.100.31";
      extraVeths.side = { };
    };
  };
  # コンテナがDNATでポートを転送する。
  withForwardPorts = evaluate {
    containers.forwarded.forwardPorts = [
      {
        containerPort = 22;
        hostPort = 2222;
        protocol = "tcp";
      }
    ];
  };
  # 構成をホストの外に持つコンテナが、`guestUsers`を中の構成に持って、サービスユーザを使う。
  withGuestUsers =
    guestUsers:
    evaluate {
      serviceUser.guest = {
        uid = 604;
        gid = 605;
      };
      containers.guest = {
        flake = "github:example/example#guest";
        local = {
          serviceUser = true;
          guestConfig.users = guestUsers;
        };
      };
    };
  failedAssertions = config: lib.filter (a: !a.assertion) config.assertions;
  inherit (evaluated) containers;
  containerUnits = evaluated.systemd.services;

  # `serviceUser`の宣言が無いコンテナ。
  undeclared = evaluate { containers.missing.local.persist = [ "/var/lib/missing" ]; };
  evaluates = value: (builtins.tryEval (builtins.deepSeq value true)).success;

  show = builtins.toJSON;
in
assert lib.assertMsg (
  containers.pick.local.serviceUser && containers.identity.local.serviceUser
) "`local.persist`を宣言したコンテナの`local.serviceUser`が有効になりません";
assert lib.assertMsg (
  !containers.plain.local.serviceUser
) "何も宣言していないコンテナの`local.serviceUser`が有効になっています";
assert lib.assertMsg (
  evaluated.users.users == {
    pick = {
      uid = 600;
      group = "pick";
      isSystemUser = true;
    };
    identity = {
      uid = 602;
      group = "identity";
      isSystemUser = true;
    };
  }
) "ホスト側のユーザが違います: ${show evaluated.users.users}";
assert lib.assertMsg (
  evaluated.users.groups == {
    pick.gid = 601;
    identity.gid = 603;
  }
) "ホスト側のグループが違います: ${show evaluated.users.groups}";
assert lib.assertMsg (
  containers.pick.config.users == {
    users.pick = {
      uid = 600;
      group = "pick";
      isSystemUser = true;
    };
    groups.pick.gid = 601;
  }
) "コンテナ側のユーザが違います: ${show containers.pick.config.users}";
assert lib.assertMsg (!(containers.plain.config ? users)) "何も宣言していないコンテナにユーザが入っています";
assert lib.assertMsg (
  !(evaluates undeclared.users.users)
) "`serviceUser`の宣言が無いコンテナのホスト側のユーザが評価できてしまいます";
assert lib.assertMsg (
  !(evaluates undeclared.containers.missing.config.users)
) "`serviceUser`の宣言が無いコンテナのコンテナ側のユーザが評価できてしまいます";
assert lib.assertMsg (
  containers.pick.extraFlags == [
    "--bind-ro=/run/shared/pick:/run/pick-shared:idmap"
    "--bind=/var/lib/pick:/var/lib/pick:idmap"
  ]
  && containers.pick.bindMounts == { }
) "`pick`のコンテナがidmap付きの`extraFlags`で渡していません: ${show containers.pick.extraFlags}";
assert lib.assertMsg (
  containerUnits."container@pick".unitConfig.RequiresMountsFor == [
    "/run/shared/pick"
    "/var/lib/pick"
  ]
) "`pick`のコンテナの`RequiresMountsFor`が違います";
assert lib.assertMsg (
  containers.identity.extraFlags == [ ]
  &&
    containers.identity.bindMounts == {
      "/run/identity-shared" = {
        hostPath = "/run/shared/identity";
        isReadOnly = true;
      };
      "/var/lib/identity" = {
        hostPath = "/var/lib/identity";
        isReadOnly = false;
      };
    }
) "`identity`のコンテナが`bindMounts`で渡していません: ${show containers.identity.bindMounts}";
assert lib.assertMsg (
  !(containerUnits ? "container@identity")
) "`bindMounts`で渡すコンテナに`RequiresMountsFor`を足しています";
assert lib.assertMsg (
  evaluated.systemd.tmpfiles.rules == [
    "d /var/lib/identity 0750 identity identity -"
    "d /var/lib/pick 0750 pick pick -"
  ]
) "残すディレクトリのtmpfilesの宣言が違います: ${show evaluated.systemd.tmpfiles.rules}";
assert lib.assertMsg (
  containers.pick.hostAddress6 == "fdf2:a855:5a3f:100::10"
  && containers.pick.localAddress6 == "fdf2:a855:5a3f:100::11"
  && containers.pick.hostAddress == null
  && containers.pick.localAddress == null
) "`machineAddresses`のあるコンテナのアドレスが違います";
assert lib.assertMsg (
  containers.pick.config.networking.useHostResolvConf == false
  && containers.pick.config.services.resolved.enable
) "アドレスを持つコンテナに名前解決の設定が入っていません";
# 表が渡らなくても評価も起動も通り、インターネットの宛先でIPv4が先に並ぶだけになる。
assert lib.assertMsg (
  containers.pick.config.networking.getaddrinfo.label."fdf2:a855:5a3f::/48" or null == 1
) "コンテナにIPv6の宛先を先に並べるラベルの表が入っていません";
assert lib.assertMsg (
  containers.identity.localAddress6 == null
  && !(containers.identity.config ? networking.useHostResolvConf)
  && !(containers.identity.config ? services.resolved.enable)
) "アドレスを持たないコンテナに名前解決の設定が入っています";
assert lib.assertMsg (
  evaluated.systemd.network == {
    enable = true;
    networks = {
      # IPv6を先に並べて、プレフィックス長は相手だけを指す長さに置き換える。
      "20-dual-stack-veth" = {
        matchConfig.Name = "ve-dual-stack";
        linkConfig.RequiredForOnline = "no";
        addresses = [
          { Address = "fd00::1/128"; }
          { Address = "192.168.100.50/32"; }
        ];
        routes = [
          { Destination = "fd00::2/128"; }
          { Destination = "192.168.100.51/32"; }
        ];
      };
      "20-pick-veth" = {
        matchConfig.Name = "ve-pick";
        linkConfig.RequiredForOnline = "no";
        addresses = [ { Address = "fdf2:a855:5a3f:100::10/128"; } ];
        routes = [ { Destination = "fdf2:a855:5a3f:100::11/128"; } ];
      };
      "20-prefixed-address-veth" = {
        matchConfig.Name = "ve-prefixed-address";
        linkConfig.RequiredForOnline = "no";
        addresses = [ { Address = "192.168.100.10/32"; } ];
        routes = [ { Destination = "192.168.100.11/32"; } ];
      };
    };
  }
) "ホスト側のvethの`.network`が違います: ${show evaluated.systemd.network}";
assert lib.assertMsg (
  containerUnits."container@pick".postStart == ""
  && containerUnits."container@prefixed-address".postStart == ""
) "ホスト側のvethを設定するコンテナの`postStart`が空になっていません";
assert lib.assertMsg (
  lib.trim containerUnits."container@bridged".postStart == upstreamPostStart
  && !(containerUnits ? "container@plain")
  && !(containerUnits ? "container@shared-network")
) "ホスト側のvethを設定しないコンテナの`postStart`を書き換えています";
assert lib.assertMsg (
  failedAssertions evaluated == [ ]
) "`extraVeths`の表明が、対象ではないコンテナで落ちています:${show (failedAssertions evaluated)}";
assert lib.assertMsg (
  lib.length (failedAssertions withExtraVeths) == 1
) "ホスト側のvethを設定するコンテナが`extraVeths`を持っても表明が落ちません";
assert lib.assertMsg (
  lib.length (failedAssertions withForwardPorts) == 1
) "コンテナが`forwardPorts`を持っても表明が落ちません";
assert lib.assertMsg (
  failedAssertions (withGuestUsers {
    users.guest.uid = 604;
    groups.guest.gid = 605;
  }) == [ ]
) "中の構成が同じIDでサービスユーザを宣言しているのに表明が落ちています";
assert lib.assertMsg (lib.all
  (guestUsers: lib.length (failedAssertions (withGuestUsers guestUsers)) == 1)
  [
    {
      users = { };
      groups = { };
    }
    {
      users.guest.uid = 606;
      groups.guest.gid = 605;
    }
    {
      users.guest.uid = 604;
      groups.guest.gid = 606;
    }
  ]
) "中の構成のサービスユーザが無いかIDが違っても表明が落ちません";
assert lib.assertMsg (
  !((evaluate { containers.plain = { }; }).systemd ? network)
) "ホスト側のvethを設定するコンテナが無いのにsystemd-networkdを有効にしています";
true
