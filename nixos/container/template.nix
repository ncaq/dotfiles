/**
  NixOS Containerの定義の定型を、`containers.<name>`自身に持たせる。

  どのコンテナにも共通する設定を、
  既定値と`containers.<name>.local`の宣言から生成する。
  個々のコンテナの定義には、そのコンテナに固有のことだけが残る。

  別の名前空間にせず`containers`のsubmoduleを拡張しているのは、
  ここで表せないものを素の`containers.<name>`のオプションでそのまま書けるようにするため。
  既定値は`mkDefault`なので、個々のコンテナで上書きできる。
*/
{
  lib,
  pkgs,
  config,
  localLib,
  machineGetaddrinfoLabel,
  ...
}:
let
  hostConfig = config;
  idsOf =
    name:
    hostConfig.serviceUser.${name}
      or (throw "containers.${name}.local.serviceUser: serviceUser.${name}が宣言されていません");
  userOf = name: {
    inherit (idsOf name) uid;
    group = name;
    isSystemUser = true;
  };
  withServiceUser = lib.filterAttrs (_: c: c.local.serviceUser) config.containers;
  withPersist = lib.filterAttrs (_: c: c.local.persist != [ ]) config.containers;
  withIdmapBindMounts = lib.filterAttrs (
    _: c: usesIdmap c && c.local.idmapBindMounts != { }
  ) config.containers;
  idmapBindFlag =
    path: mount: "--bind${lib.optionalString mount.isReadOnly "-ro"}=${mount.hostPath}:${path}:idmap";
  # nixpkgsのコンテナのモジュールが`/nix/store`をidmapで渡すのと同じ条件。
  usesIdmap = c: c.privateUsers == "pick" || (lib.isInt c.privateUsers && c.privateUsers > 0);
  # nixpkgsのコンテナのモジュールが`postStart`でホスト側のvethを設定するのと同じ条件。
  # アドレスのオプションが効くのは`privateNetwork`の時だけで、
  # ブリッジに繋ぐvethはアドレスを持たない。
  hasVethAddress =
    c:
    c.privateNetwork
    && c.hostBridge == null
    && lib.any (address: address != null) [
      c.hostAddress6
      c.localAddress6
      c.hostAddress
      c.localAddress
    ];
  withVeth = lib.filterAttrs (_: hasVethAddress) config.containers;
  # vethは1対1なので、相手だけを指すプレフィックス長にする。
  # nixpkgsのオプションはプレフィックス長を付けた形も受け付けるので外す。
  hostPrefix =
    length: address:
    lib.optional (address != null) "${lib.head (lib.splitString "/" address)}/${toString length}";
  hostInterfaceOf = name: localLib.nspawnIfname "ve-${name}";
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        let
          cfg = config.local;
          addr = hostConfig.machineAddresses.${name} or null;
          networked = config.localAddress6 != null || config.localAddress != null;
        in
        {
          options.local = {
            # 縮めた後の名前を`lib/nspawn-ifname.nix`で計算するので、
            # 名前の長いコンテナ同士が同じ先頭を持っていても、それぞれの正確な名前になる。
            hostInterface = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = hostInterfaceOf name;
              defaultText = lib.literalMD "コンテナ名から導いたvethの名前。15文字に収まらない名前はnspawnが縮めた後の名前";
              description = ''
                vethのホスト側のインタフェース名。
                nftablesの`iifname`や`networking.firewall.interfaces`に渡せる、実際に付く主名。
              '';
            };
            # ephemeralなコンテナでは動的に割り当てたIDの記録が起動ごとに消えるので、
            # bind mountしたディレクトリの所有権がずれないようにIDを固定する。
            # ホスト側にも作るのは、その所有者をホストから名前で扱うため。
            #
            # `local.persist`のように所有者になるユーザを必要とする宣言は、これを自動で有効にする。
            # 直接書くのは、それらを使わずにユーザだけが要る時に限る。
            serviceUser = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                `serviceUser.<name>`のIDで、コンテナと同じ名前のユーザとグループを、
                ホストとコンテナの両方に作るか。
                構成をホストの外に持つコンテナの中には作れないので、中の構成が同じIDで宣言する。
              '';
            };
            # ホスト側に`0750`でサービスユーザの所有として用意して、
            # `local.idmapBindMounts`へ読み書きできる形で足す。
            #
            # コンテナの中のサービスがそのディレクトリをStateDirectoryにしていると、
            # モードは起動ごとにsystemdが強制する。
            # 既定の`0755`のままだと、ブート直後とサービスの起動後でモードが変わるので、
            # サービスの`StateDirectoryMode`も`0750`にする。
            persist = lib.mkOption {
              type = lib.types.listOf lib.types.path;
              default = [ ];
              description = ''
                コンテナの再作成をまたいで残すディレクトリ。
                ホストとコンテナで同じパスになり、サービスユーザが所有する。
              '';
            };
            guestConfig = lib.mkOption {
              type = lib.types.nullOr lib.types.raw;
              default = if config.flake == null then config.config else null;
              defaultText = lib.literalMD "`flake`を書いていなければ`containers.<name>.config`、書いていれば`null`";
              description = ''
                コンテナの中の構成。
                構成をホストの外に持つかを問わずに全てのコンテナを見るものが読む。
                `flake`を書いたコンテナは`containers.<name>.config`を持たないので、必ず渡す。
              '';
            };
            # `pick`では素のbind mountだと所有者が無効なUIDに見えて、
            # 所有者やグループに許した操作ができないので、
            # idmapで数値のIDをホストとコンテナで同一視させる。
            #
            # idmapped mountに対応しないファイルシステムからは渡せない。
            # sops-nixが秘密情報を置くramfsがそうで、
            # 秘密情報は`--load-credential`でコンテナのPID 1へ渡す。
            idmapBindMounts = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    hostPath = lib.mkOption {
                      type = lib.types.str;
                      description = "ホスト側のパス。";
                    };
                    isReadOnly = lib.mkOption {
                      type = lib.types.bool;
                      default = true;
                      description = "読み取り専用で渡すか。";
                    };
                  };
                }
              );
              default = { };
              description = ''
                ホストと同じ数値のIDの所有者で見せるbind mount。
                キーはコンテナの中のパス。
                ユーザ名前空間を持つコンテナではidmapで渡す。
              '';
            };
          };

          config = lib.mkMerge [
            {
              # ソケットで起動するコンテナだけが切る。
              autoStart = lib.mkDefault true;
              # 残すものは`local.persist`で明示する。
              ephemeral = lib.mkDefault true;
              privateNetwork = lib.mkDefault true;
              # 毎起動ランダムな高位のUID範囲へマップして、
              # コンテナを脱出されてもホスト上では無権限のUIDになるようにする。
              # `identity`と違ってコンテナ内のrootがホストのUID 0を持たない。
              privateUsers = lib.mkDefault "pick";
              # 残すディレクトリには所有者になるユーザが要る。
              local.serviceUser = lib.mkIf (cfg.persist != [ ]) true;
              local.idmapBindMounts = lib.genAttrs cfg.persist (path: {
                hostPath = path;
                isReadOnly = false;
              });
              # `flake`を書いた、構成をホストの外に持つコンテナは、
              # 中の構成をこのホストの構成の一部として持たず、
              # `/nix/var/nix/profiles/per-container/<name>`のプロファイルから起動する。
              # nixpkgsは`config`と`flake`の両方が定義されていると評価を止めるので、
              # そのコンテナの`config`へは何も入れない。
              # ここで中へ入れるものと、
              # `dns.nix`のフォールバックのDNSと、`log.nix`のjournalの送り先は、
              # そのコンテナの構成が自分で持つ。
              # ホスト側の設定は他のコンテナと同じに効く。
              # 今は`nixos/host/seminar/ynspise.nix`がこの形で、
              # 中の構成は`nixos/host/ynspise.nix`にある。
              config = lib.mkIf (config.flake == null) {
                # コンテナは既定ではホストの`pkgs`を引き継がず、
                # コンテナごとにnixpkgsを読み込み直す。
                # 同じパッケージのderivationをコンテナの数だけ評価し直すことになり、
                # どれもホストの構成から参照されたままなので、その分がそのまま評価のメモリの使用量に積み上がる。
                # ホストの`pkgs`を渡すので、
                # コンテナの中のパッケージにもホストのoverlayとunfreeの許可が効く。
                nixpkgs.pkgs = pkgs;
                system.stateVersion = lib.mkDefault hostConfig.system.stateVersion;
                # コンテナにはホストのタイムゾーンが伝播しないので、
                # 渡さないとUTCになってログやファイル名の時刻がホストとずれる。
                time.timeZone = lib.mkDefault hostConfig.time.timeZone;
                # firewallのバックエンドを、ホストやmicroVMと同じnftablesにする。
                # ホストと同じ言語と同じ設定項目でルールを書けて、
                # `extraInputRules`のようなnftablesのバックエンドにしか無い設定項目も、
                # コンテナごとにバックエンドを切り替えずに使える。
                # nftablesを前提にした書き方の注意は`nixos/core/nftables.nix`に書いている。
                # `pick`のユーザ名前空間の中でも、
                # コンテナが自分のネットワーク名前空間に持つルールセットは読み込める。
                # nftablesのモジュールが入れる`ip_tables`の読み込み禁止は、
                # コンテナの中の`/etc/modprobe.d`に書かれるだけで、
                # カーネルモジュールを読み込むホストには効かない。
                networking.nftables.enable = lib.mkDefault true;
                # IPv6の宛先を先に並べさせる。
                networking.getaddrinfo.label = machineGetaddrinfoLabel;
                # アドレスを持つコンテナは、名前解決をコンテナの中のsystemd-resolvedに任せる。
                # ホストの`resolv.conf`が指すのはホストのloopbackのスタブで、
                # 自分のネットワークを持つコンテナからは届かない。
                # フォールバックのDNSサーバは`dns.nix`が揃えている。
                #
                # `networking.useHostResolvConf`を切るのは、
                # nixpkgsのresolvedのモジュールが有効なままだと評価を止めるため。
                # コンテナ向けの既定値は`mkDefault true`なので、`mkForce`は要らない。
                networking.useHostResolvConf = lib.mkIf networked false;
                services.resolved.enable = lib.mkIf networked (lib.mkDefault true);
                users = lib.mkIf cfg.serviceUser {
                  users.${name} = userOf name;
                  groups.${name}.gid = (idsOf name).gid;
                };
              };
            }
            (lib.mkIf (addr != null) {
              hostAddress6 = lib.mkDefault addr.host6;
              localAddress6 = lib.mkDefault addr.guest6;
              hostAddress = lib.mkDefault addr.host4;
              localAddress = lib.mkDefault addr.guest4;
            })
            # `bindMounts`はマウントオプションを渡せないので、idmapは`extraFlags`で渡す。
            (lib.mkIf (usesIdmap config) {
              extraFlags = lib.mapAttrsToList idmapBindFlag cfg.idmapBindMounts;
            })
            (lib.mkIf (!usesIdmap config) {
              bindMounts = lib.mapAttrs (_: mount: {
                inherit (mount) hostPath isReadOnly;
              }) cfg.idmapBindMounts;
            })
          ];
        }
      )
    );
  };

  config = {
    assertions =
      lib.mapAttrsToList (name: c: {
        assertion = c.extraVeths == { };
        message = "containers.${name}.extraVeths: ホスト側のvethをsystemd-networkdで設定するために`postStart`を空にしているので、`extraVeths`は設定されません";
      }) withVeth
      ++ lib.mapAttrsToList (name: c: {
        assertion =
          c.flake == null
          || (
            c.local.guestConfig.users.users.${name}.uid or null == (idsOf name).uid
            && c.local.guestConfig.users.groups.${name}.gid or null == (idsOf name).gid
          );
        message = "containers.${name}.local.serviceUser: 構成をホストの外に持つコンテナの中にはユーザを作れないので、中の構成で`${name}`のユーザとグループを`serviceUser.${name}`と同じIDで宣言してください";
      }) withServiceUser
      ++ lib.mapAttrsToList (name: c: {
        assertion = c.forwardPorts == [ ];
        message = "containers.${name}.forwardPorts: DNATで転送するとinputのfirewallで相手を絞れないので、`local.socketForward`で中継してください(`nixos/container/socket-forward.nix`)";
      }) config.containers
      ++ lib.mapAttrsToList (name: c: {
        assertion = c.flake == null || c.local.guestConfig != null;
        message = "containers.${name}.local.guestConfig: 構成をホストの外に持つコンテナは、中の構成を渡してください";
      }) config.containers;

    users = {
      users = lib.mapAttrs (name: _: userOf name) withServiceUser;
      groups = lib.mapAttrs (name: _: { inherit (idsOf name) gid; }) withServiceUser;
    };

    systemd = {
      # vethのアドレスを持つコンテナは、
      # ホスト側のアドレスとコンテナ宛のルートをsystemd-networkdで設定する。
      # nixpkgsのコンテナのモジュールは、これらを`container@<name>.service`の`postStart`で設定する。
      # `postStart`はコンテナの中の起動が終わってreadyになるまで動かないので、
      # コンテナの中のサービスが起動する時点では、ホスト側に戻りの経路がまだ無い。
      # 起動の途中で外へ繋ぐサービスは応答を受け取れず、
      # タイムアウトで一度失敗して、それからコンテナがreadyになる。
      # systemd-networkdはvethが作られた直後に設定するので、この順序の問題が起きない。
      network = lib.mkIf (withVeth != { }) {
        enable = true;
        # ここで宣言する`.network`が先に一致するので、
        # systemdに同梱の`80-container-ve.network`はこれらのvethには使われない。
        # あちらが有効にするDHCPサーバやmasqueradeには頼っていない。
        # 外へ出る経路は、`nixos/isolate/machine-mapping.nix`が有効にするNATモジュールで作っている。
        # vethをNATの内側に入れるのは`machines.nix`。
        networks = lib.mapAttrs' (
          name: c:
          lib.nameValuePair "20-${name}-veth" {
            # `local.hostInterface`を使わず、完全な`ve-<コンテナ名>`を書く。
            # systemd-networkdの`Name=`はaltnameにも一致するので、
            # 名前が15文字を超えて主名が縮められても一致する。
            # `local.hostInterface`は縮めた後の名前を計算で求めたもので、
            # systemdが縮め方を変えると実機と合わなくなる。
            # アドレスの設定は、その計算に頼らない書き方にしておく。
            matchConfig.Name = "ve-${name}";
            # 相手のコンテナが起動するまで設定が終わらない内向きのリンクなので、
            # ホストがオンラインかどうかの判定には含めない。
            linkConfig.RequiredForOnline = "no";
            addresses = map (Address: { inherit Address; }) (
              hostPrefix 128 c.hostAddress6 ++ hostPrefix 32 c.hostAddress
            );
            routes = map (Destination: { inherit Destination; }) (
              hostPrefix 128 c.localAddress6 ++ hostPrefix 32 c.localAddress
            );
          }
        ) withVeth;
      };
      tmpfiles.rules = lib.concatLists (
        lib.mapAttrsToList (
          name: c: map (path: "d ${path} 0750 ${name} ${name} -") c.local.persist
        ) withPersist
      );
      services = lib.mkMerge [
        # `extraFlags`のbind mountには`bindMounts`と違って`RequiresMountsFor`が自動で付かないので、ここで足す。
        (lib.mapAttrs' (
          name: c:
          lib.nameValuePair "container@${name}" {
            unitConfig.RequiresMountsFor = lib.mapAttrsToList (
              _: mount: mount.hostPath
            ) c.local.idmapBindMounts;
          }
        ) withIdmapBindMounts)
        # nixpkgsの`postStart`を残すと、
        # `ip addr add`と`ip route add`が、systemd-networkdが先に設定したものと衝突して失敗する。
        # 空にすると`extraVeths`の設定も消えるので、`extraVeths`を持つコンテナは評価を止める。
        (lib.mapAttrs' (
          name: _: lib.nameValuePair "container@${name}" { postStart = lib.mkForce ""; }
        ) withVeth)
      ];
    };
  };
}
