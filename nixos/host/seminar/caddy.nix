{ lib, config, ... }:
let
  tailscaleInterface = config.services.tailscale.interfaceName;
  tailscaleIpv6Range = config.local.tailscale.ipv6Range;
  internalHostAddrs = lib.attrNames config.local.caddyInternalHosts;
  # niks3の各インスタンスの名前と転送先。
  niks3Backends = lib.mapAttrs' (
    name: endpoint: lib.nameValuePair "${name}.ncaq.net" "http://${endpoint}"
  ) config.local.niks3.endpoints;
  # niks3の名前へは、CloudflareのWAFと同じく静的なAPIトークンを通さない。
  # ここへ繋ぐのは持ち込まれたコードが動くランナのジョブなので、
  # Cloudflare Tunnelを通らないこの入口で静的なAPIトークンが使えると、
  # 漏れたトークンで任意のNARをサーバの署名付きで置けてしまう。
  # 静的なAPIトークンはTailscale Serviceの入口からだけ使う(`niks3.nix`)。
  # 通す形とその理由はinfra.ncaq.netの`cloudflare/seminar_niks3.tf`に揃える。
  #
  # niks3は先頭の`Authorization`だけで認証するが、
  # `header_regexp`は同名のヘッダのどれか1つが一致すれば一致とみなすので、
  # 後ろにJWTの形の値を足すと静的なAPIトークンが通ってしまう。
  # プレースホルダの`{http.request.header.Authorization}`は全ての値を`,`で繋いだ文字列なので、
  # それを`vars_regexp`で末尾まで当てて、値が1つで許可した形の時だけ通す。
  # 複数の`Authorization`を丸ごと拒否するのは、
  # infra.ncaq.netのWAFの`suspicious_headers`と同じ扱いになる。
  # JWTにもBasic認証のbase64にも`,`は現れない。
  niks3StaticTokenGuard = ''
    @staticToken {
      header Authorization *
      not vars_regexp {http.request.header.Authorization} "^(Bearer eyJ|Basic bml4OmV5S)[^,]*$"
    }
    respond @staticToken 403
  '';
  # ホスト上のCaddyが受ける名前から、転送先への対応。
  # どのアドレスで受けるかは、下の2つのオプションで名前を向けたアドレスから組み立てる。
  backends = {
    "garage.ncaq.net" = "http://[${config.machineAddresses.garage.guest6}]:3900";
  }
  // niks3Backends;
  # niks3へ登録する側が向ける名前。
  # niks3への登録の要求をniks3の名前へ、
  # 登録するNARの本体をniks3が発行するpresigned URLの`garage.ncaq.net`へ送るので、両方を向ける。
  # 使うインスタンスを選ぶのはジョブの方なので、どのインスタンスの名前も向ける。
  niks3ClientNames = [ "garage.ncaq.net" ] ++ lib.attrNames niks3Backends;
  # コンテナとmicroVMのうち、ホスト上のCaddyへ向ける名前を持つものと、その名前。
  # ランナの一覧は`github-runner/github-runner-x64.nix`の定義から来る。
  machineNames =
    lib.mapAttrs (_: _: [ "garage.ncaq.net" ]) config.local.niks3.instances
    // {
      # 中からキャッシュへ登録する時に、ランナと同じく繋ぐ。
      # 中の`/etc/hosts`はynspiseの構成(`nixos/host/ynspise/network.nix`)が持つ。
      ynspise = niks3ClientNames;
    }
    // lib.mapAttrs (_: _: niks3ClientNames) config.local.githubRunnerContainers;
  # その名前を向けているアドレス。Caddyはここだけで待ち受ける。
  bindAddrsOf =
    name:
    lib.attrNames (
      lib.filterAttrs (_: lib.elem name) (
        lib.zipAttrsWith (_: lib.concatLists) (
          [ config.local.caddyInternalHosts ] ++ lib.attrValues config.local.caddyMachineHosts
        )
      )
    );
  # 名前を向けているのにCaddyが受けていない名前。
  unservedNames = lib.subtractLists (lib.attrNames backends) (
    lib.unique (
      lib.concatLists (lib.attrValues config.local.caddyInternalHosts ++ lib.attrValues machineNames)
    )
  );
in
{
  options.local = {
    # ホスト上でgarage.ncaq.netをローカルのCaddyへ向けます。
    # garage.ncaq.netはniks3が発行するpresigned URLのアップロード先なので、
    # ホストからniks3-privateへのキャッシュのアップロードがマシン内で完結します。
    # 向き先は用途に対応するvethのホスト側アドレスにして、
    # 障害の切り分けが素直になるようにします。
    #
    # niks3の名前は、ホスト自身のためにはここへ向けません。
    # ホストのnix-daemonは、CIランナのジョブの分も含めてTailscale Service経由のniks3-privateを優先して取得に使い、
    # ホストからniks3へ登録する時もTailscale Serviceへ繋ぐので、
    # 内部の経路を持つ意味がありません。
    # ランナのジョブがキャッシュへ登録する時は、自分で繋ぎます。
    # そのためにランナには下の`caddyMachineHosts`で名前を向けます。
    #
    # ここに書いた名前は、seminarをexit nodeにしている端末にも内部アドレスとして見えます。
    # exit nodeを使う端末は全てのDNSクエリをexit node側のtailscaledへ送り、
    # exit node側のtailscaledは`/etc/resolv.conf`の先頭のnameserverへ問い合わせます。
    # seminarではそれがsystemd-resolvedのstubで、
    # systemd-resolvedは`/etc/hosts`の内容も答えに使うためです。
    # その端末が内部アドレスへ辿り着けるようにする経路広告は`tailscale-exit-node.nix`にあり、
    # このオプションのアドレスをそのまま広告します。
    # 届いた接続をfirewallで受け入れる許可も、
    # 下の`networking.firewall`でこのオプションのアドレスから組み立てます。
    # `networking.hosts`に直接書かずオプションにしているのは、
    # 名前の向き先と経路広告とfirewallの許可を手で揃える必要を無くすためです。
    # どれかだけ変えると、
    # 名前は引けるのにエラーも出ずに繋がらなくなります。
    #
    # ただしinfra.ncaq.net側の経路の承認とACLまでは追従しません。
    # ここへ名前を足す時は、
    # infra.ncaq.netの`tailscale/subnet-route.tf`と`tailscale/access-policy.tf`に、
    # 同じアドレスを足すことが要ります。
    caddyInternalHosts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      readOnly = true;
      default = {
        ${config.machineAddresses.garage.host6} = [ "garage.ncaq.net" ];
      };
      description = ''
        ホスト上のCaddyへ向ける名前の、vethのホスト側アドレスから名前のリストへの対応。
        `networking.hosts`と`tailscale-exit-node.nix`の経路広告とTailscaleからのfirewallの許可が、
        ここから組み立てる。
      '';
    };

    # コンテナとmicroVMの中で、名前をホスト上のCaddyへ向けます。
    # 向き先は、そのマシンのvethやTAPのホスト側アドレスです。
    # 同じサーバ上の通信なのにCloudflare Tunnelを往復するのを避けて、マシン内で完結させます。
    #
    # 値は`networking.hosts`の形で、使うマシンの定義が自分の名前で引いてそのまま渡します。
    # Caddyが待ち受けるアドレスと、そのマシンからの接続をfirewallで受け入れる許可も、
    # 同じ対応から組み立てます。
    # 名前を向けたのに待ち受けや許可が無いと、
    # 名前は引けるのに繋がらず、キャッシュを使う側は時間切れを待ってから諦めるだけになります。
    #
    # ここの名前はマシンの中の`/etc/hosts`にしか書かないので、
    # exit node経由の端末には見えず、経路の広告も要りません。
    caddyMachineHosts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf (lib.types.listOf lib.types.str));
      readOnly = true;
      default = lib.mapAttrs (machine: names: {
        ${config.machineAddresses.${machine}.host6} = names;
      }) machineNames;
      description = ''
        コンテナとmicroVMの名前から、その中でホスト上のCaddyへ向ける名前の`networking.hosts`への対応。
        Caddyが待ち受けるアドレスとそのマシンからのfirewallの許可が、ここから組み立てる。
      '';
    };
  };

  config = {
    services.caddy = {
      enable = true;
      email = "ncaq@ncaq.net";
      # コンテナとmicroVMとホスト自身から、Garageとniks3へのTLS termination proxy。
      # 同じサーバ上の通信なのにいちいちCloudflare Tunnelを経由すると無駄なので、
      # ローカルのCaddyで通信を橋渡しします。
      # 使う側の`hosts`で名前をここへ向け、
      # Caddy(Let's Encrypt証明書)経由で転送先に直接HTTP接続することでバイパスします。
      # それにより`https://garage.ncaq.net/...`のpresigned URLも、
      # `https://niks3-public.ncaq.net/`のようなniks3のURLも、外と同じまま使えます。
      # 外部クライアント(GitHubホステッドのランナなど)はCloudflare Tunnel経由でアクセスします。
      # ホストの443を完全に占有してしまわないように、
      # その名前を向けているvethやTAPのホスト側アドレスのみにバインドします。
      #
      # どこからも向けられていない名前の仮想ホストは作りません。
      # ランナとynspiseの定義を全て外した時のniks3の名前がそうなります。
      # 作ると引数の無い`bind`になり、どこで待ち受けるかがCaddyの暗黙の挙動で決まります。
      # Caddy 2.11.9はその仮想ホストを設定ごと落としますが、それには頼りません。
      virtualHosts = lib.mapAttrs (name: backend: {
        useACMEHost = name;
        extraConfig = ''
          bind ${lib.concatMapStringsSep " " (addr: "[${addr}]") (bindAddrsOf name)}
          ${lib.optionalString (niks3Backends ? ${name}) niks3StaticTokenGuard}
          reverse_proxy ${backend}
        '';
      }) (lib.filterAttrs (name: _: bindAddrsOf name != [ ]) backends);
    };
    networking = {
      # 名前の向き先は`local.caddyInternalHosts`を参照。
      hosts = config.local.caddyInternalHosts;
      firewall = {
        # 名前をホストのCaddyへ向けているコンテナとmicroVMからは、
        # その名前を向けたアドレスのCaddyの443への接続だけを許可する。
        # 他のマシンがvethやTAPのホスト側アドレスの443へ繋ぐ用途は無い。
        #
        # インタフェースだけで許可すると、
        # そのマシンからはホストの他のアドレスの443にもinputとして届く。
        # LANやTailscaleのアドレスや、他のマシンのvethのホスト側アドレスがそうで、
        # `local.machineEgress`が絞るのは転送だけなのでそこでは止まらない。
        # 今は443で待ち受けるのがアドレスを限定したCaddyだけでも、
        # 後から足したサービスがそのままCIのジョブから届くようになるので、宛先も条件にする。
        #
        # インタフェース名は、コンテナのvethは名前が長いと縮められ、
        # microVMのTAPは名前を導けないので、
        # どちらの実際の名前も持っている`local.machineEgress.<name>.interface`を使う。
        #
        # Tailscaleからは、
        # `tailscale-exit-node.nix`が経路を広告している`local.caddyInternalHosts`のアドレスの443への接続だけを許可する。
        # exit node経由の端末がここの名前を引くと、このアドレスへ繋ぎに来る。
        # `local.caddyMachineHosts`のアドレスでもCaddyは待ち受けているが、広告していないので開けない。
        #
        # tailscaledも自前のテーブルでTailscaleのインタフェースから入るパケットを許可しているが、
        # nftablesでは同じフックの全てのベースチェインを通る必要があり、
        # NixOSのfirewallで許可しないと落ちる。
        # どの端末がこのアドレスへ届くかは、さらにtailnetのACLで絞っている。
        extraInputRules =
          lib.concatStrings (
            lib.mapAttrsToList (machine: hosts: ''
              iifname "${
                config.local.machineEgress.${machine}.interface
              }" ip6 daddr { ${lib.concatStringsSep ", " (lib.attrNames hosts)} } tcp dport 443 accept comment "Caddy from ${machine}"
            '') config.local.caddyMachineHosts
          )
          + ''
            iifname "${tailscaleInterface}" ip6 saddr ${tailscaleIpv6Range} ip6 daddr { ${lib.concatStringsSep ", " internalHostAddrs} } tcp dport 443 accept comment "Caddy from tailnet via subnet route"
          '';
      };
    };
    # vethとTAPのインタフェースはコンテナやmicroVMの起動時に作成されるため、
    # Caddy起動時にはまだバインド先IPが存在しない場合がある。
    # ip_nonlocal_bindを有効にして未割当アドレスへのバインドを許可する。
    # IPv6ではアドレスが付いた直後の重複検出(DAD)が終わるまでの間も、
    # これが無いとバインドに失敗する。
    # 待ち受けるアドレスはIPv6だけなので、IPv6の側だけを有効にする。
    boot.kernel.sysctl."net.ipv6.ip_nonlocal_bind" = 1;

    assertions = [
      {
        assertion = unservedNames == [ ];
        message = "local.caddyInternalHostsかlocal.caddyMachineHostsで向けている名前を、ホスト上のCaddyが受けていません: ${lib.concatStringsSep ", " unservedNames}";
      }
    ];
  };
}
