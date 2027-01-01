/**
  実機のHome Assistantのコンテナの中身を、ホストをブートせずに動かすNixOS Testを作る関数。

  テストは以下のマシンのうち、使うものだけを`symbols`に書く。
  どのテストでも同じ名前と役割になる。

  - `hass`: 実機のコンテナの中と同じ構成
  - `host`: ホストの側。コンテナとvethで繋がっていて、cloudflaredの代わりにHome Assistantへ繋ぐ
  - `lan`: 自宅LANの機器の側。コンテナのmacvlanと同じLANに居る

  実機でnspawnとホストが用意するインタフェースとアドレスは、ここで代わりに用意する。
  コンテナの外枠が決めるユーザ名前空間とbind mountはここには無いので、
  ホストのD-Busの認証のようにそれが要るものは、ブートテストの`home-assistant`が見る。
*/
{
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config pkgs;
  inherit (pkgs) lib;
  address = config.machineAddresses.hass;
  inherit (config.local.homeAssistant) guestLanInterface;
  hass = config.containers.hass.config;
  password = "correct horse battery staple";
  # `host`と`lan`のマシンの、`hass`へ繋がるインタフェース。
  peerInterface = "peer";

  # `containerDefinitions`が作るのはbind mountする場所までなので、
  # メディアの共有の中のディレクトリは、ホストのtmpfilesのルールをそのまま使って作る。
  mediaRules = lib.filter (lib.hasPrefix "d ${hass.services.home-assistant.config.homeassistant.media_dirs.local}/") config.systemd.tmpfiles.rules;

  vlans = {
    veth = 1;
    lan = 2;
  };

  # 起動した時に付けるアドレスで、DADを待たずに使えるようにする。
  toAddress = Address: {
    inherit Address;
    DuplicateAddressDetection = "none";
  };

  # `hass`の相手をするマシン。
  # 見たいのは`hass`の側のfirewallなので、こちらのfirewallは切る。
  mkPeer = vlan: network: {
    virtualisation.interfaces.${peerInterface}.vlan = vlan;
    networking.firewall.enable = false;
    services.resolved.enable = false;
    systemd.network = {
      enable = true;
      wait-online.enable = false;
      networks."10-${peerInterface}" = network // {
        matchConfig.Name = peerInterface;
      };
    };
  };
in
{
  inherit
    address
    guestLanInterface
    hass
    peerInterface
    ;

  /**
    テスト用のアカウントのパスワード。
  */
  inherit password;

  /**
    ユーザ名から、ホストが秘密情報から作るのと同じ形の、`password`でログインするアカウントのファイルを作る。
  */
  account =
    username:
    pkgs.runCommand "home-assistant-test-account-${username}.json"
      {
        nativeBuildInputs = with pkgs; [
          jq
          mkpasswd
        ];
      }
      ''
        hash=$(printf '%s' ${lib.escapeShellArg password} | mkpasswd --stdin --method=bcrypt --rounds=5)
        jq --null-input --arg username ${username} --arg hash "$hash" \
          '{username: $username, password: ($hash | @base64)}' >$out
      '';

  /**
    宣言するアカウントのファイルを、ホストが置く場所。
  */
  accountFile = "/run/home-assistant-account/account.json";

  /**
    ログインの画面が名乗るURL。
  */
  clientId = "https://${config.local.homeAssistant.hostName}/";

  /**
    Home Assistantが自分の状態を持つファイルの置き場所。
  */
  storageDir = "${hass.services.home-assistant.configDir}/.storage";

  /**
    自宅LANのIPv4アドレスを、最後の番号から作る。
  */
  lanAddress4 = number: "${lib.removeSuffix "0/24" config.local.lan.ipv4Subnet}${toString number}";

  /**
    引数:
      - `name`: テストの名前
      - `script`: テストスクリプトのファイル
      - `symbols`: テストスクリプトが受け取るマシン。
        test driverは最初に操作した時にマシンを起動する。
        `hass`は他のマシンから繋がれるだけでは起動しないので、`hass.start()`で起動する
      - `args`: テストスクリプトへ渡す引数
      - `hassModule`と`lanModule`: それぞれのマシンに足す構成
  */
  runTest =
    {
      name,
      script,
      symbols,
      args,
      hassModule ? { },
      lanModule ? { },
    }:
    testers.runNixOSTest {
      name = "home-assistant-${name}";
      extraPythonPackages = localLib.nixosTestScript.supportPackages;

      # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにする。
      node.pkgsReadOnly = false;
      # 他のマシンもnixpkgsを読み込み直さずに、同じ`pkgs`を使う。
      defaults.nixpkgs.pkgs = lib.mkDefault pkgs;

      containers = lib.getAttrs symbols {
        hass = {
          imports = localLib.containerDefinitions seminar "hass" ++ [ hassModule ];
          systemd.tmpfiles.rules = mediaRules;
          # 実機ではPostgreSQLのコンテナが、中継のソケットを`/run/postgresql`へ渡す。
          # ここでは同じ版のPostgreSQLを中で動かして、同じ場所のソケットへpeer認証で繋がせる。
          services.postgresql = {
            enable = true;
            inherit (config.containers.postgresql.config.services.postgresql) package;
            ensureDatabases = [ "hass" ];
            ensureUsers = [
              {
                name = "hass";
                ensureDBOwnership = true;
              }
            ];
          };
          virtualisation.interfaces = {
            eth0.vlan = vlans.veth;
            ${guestLanInterface}.vlan = vlans.lan;
          };
          # 実機ではnixpkgsのコンテナの起動スクリプトが、同じアドレスと経路を設定する。
          # 経路の優先度も同じになる。
          systemd.network.networks."10-veth" = {
            matchConfig.Name = "eth0";
            addresses = [ (toAddress "${address.guest6}/128") ];
            routes = [
              { Destination = "${address.host6}/128"; }
              { Gateway = address.host6; }
            ];
          };
        };

        host = mkPeer vlans.veth {
          addresses = [ (toAddress "${address.host6}/128") ];
          routes = [ { Destination = "${address.guest6}/128"; } ];
        };

        lan.imports = [
          (mkPeer vlans.lan {
            # テストが流す偽のルータの広告を、コンテナだけに受け取らせる。
            networkConfig.IPv6AcceptRA = false;
          })
          lanModule
        ];
      };

      testScript = localLib.nixosTestScript.fromFile script { inherit symbols args; };
    };
}
