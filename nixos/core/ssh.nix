{
  lib,
  config,
  username,
  ...
}:
{
  # tailnetとLAN(`nixos/server/ssh.nix`)に同じ組を開けるので、
  # 1箇所で定義してmoshの範囲などの直し漏れを防ぐ。
  options.local.ssh.firewallRule = lib.mkOption {
    # `nixos/server/ssh.nix`は各キーを個別に読んでnftablesのルールを組み立てるので、
    # キーを増やす時はそちらも直す。
    # `attrs`だとキーを足しても向こうが黙って無視して、LAN側の復旧経路だけが閉じる。
    # キーを列挙した型にして、ここを通らずにキーを増やせないようにしている。
    type = lib.types.submodule {
      options = {
        allowedTCPPorts = lib.mkOption {
          type = lib.types.nonEmptyListOf lib.types.port;
          description = "ssh/moshを受け付けるTCPポート。";
        };
        allowedUDPPortRanges = lib.mkOption {
          type = lib.types.nonEmptyListOf (
            lib.types.submodule {
              options = {
                from = lib.mkOption { type = lib.types.port; };
                to = lib.mkOption { type = lib.types.port; };
              };
            }
          );
          description = "moshを受け付けるUDPポートの範囲。";
        };
      };
    };
    readOnly = true;
    default = {
      allowedTCPPorts = config.services.openssh.ports;
      # nixpkgsの`programs.mosh`が`openFirewall`で開ける範囲と同じにする。
      # mosh-serverが既定で待ち受けを探す60001から60999を含んでいないと、
      # 切断されたセッションが溜まった時に、firewallに捨てられるポートで待ち受けてしまう。
      allowedUDPPortRanges = [
        {
          from = 60000;
          to = 61000;
        }
      ];
    };
    description = ''
      ssh/moshを受け付けるために1つのインタフェースへ開けるポートの組。
      `networking.firewall.interfaces.<name>`にそのまま代入できる形。
    '';
  };

  config = {
    services.openssh = {
      enable = true;
      # 信頼できないネットワークに繋ぐラップトップもあるので、全インタフェースには開けない。
      # 開けるのは下の`networking.firewall.interfaces`でtailnetだけ。
      openFirewall = false;
      # 鍵はNixで宣言したものだけを受け付ける。
      # ユーザの権限を奪われても、`~/.ssh/authorized_keys`に鍵を足して居座られないようにする。
      authorizedKeysInHomedir = false;
      # 鍵交換と暗号とMACはnixpkgsの推奨に任せて、上流の更新に追従する。
      # 自分で一覧を書くと、書き損じがそのまま穴になりやすい。
      enableRecommendedAlgorithms = true;
      # 安全性を左右する拒否設定は、
      # 既定値と同じものや他の設定で既に塞がっているものも明示する。
      # 複数の値を取る設定は拒否するものではなく許すものを列挙する。
      settings = {
        AllowUsers = [ username ];
        PermitRootLogin = "no";

        AuthenticationMethods = "publickey";
        PubkeyAuthentication = true;
        # nixpkgsはこれを見て、PAMのsshdからもパスワード認証を外す。
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        HostbasedAuthentication = false;
        # 鍵のファイルを他のユーザが書き換えられる時は読まない。
        StrictModes = true;

        # `~/.ssh/environment`などから`LD_PRELOAD`のような環境変数を差し込ませない。
        PermitUserEnvironment = false;

        # 転送は使うものだけを許す。
        # シェルがあれば自前で中継を立てられるので、転送の制限は防御の境界ではない。
        # 使わないものを閉じて、何を前提にしているかを読めるようにする。
        X11Forwarding = false;
        # 接続元はどれも自分のSSH鍵を自分のagentで使えるので、転送してもらう必要が無い。
        # NixOSのホストではgpg-vaultが、Termuxでは自前のgpg-agentが鍵を持つ。
        AllowAgentForwarding = false;
        # 主な用途のgpg-agentのソケットの転送は、gpg-vaultがあるので要らない。
        AllowStreamLocalForwarding = "no";
        # `AllowTcpForwarding`は上流の既定の許可に任せる。
        # 使うことも稀にあるため。
        # 明示的に`yes`を入れないのは、
        # 上流が何かしらのポリシーで止めても使うほどの情熱は持っていないため。
        # 別に`yes`になっていても転送全般の事情と同じで現状セキュリティ上の問題は無い。
        #
        # tailnetのfirewallはssh/mosh以外を閉じているので、
        # 他のホストのloopbackにだけ開いている開発サーバは`ssh -L`で中継して見る。
        # 止めるとそのたびにfirewallを開けることになり、かえって届く範囲が広がる。
        # 転送の接続はログインしたユーザの権限で張られ、firewallからはシェルの接続と同じに見える。
        # `-R`で開かせるポートは、他のホストに晒さずloopbackにだけ開く。
        # 上流が`AllowTcpForwarding`を不許可にしたらこういった使い方もやめる。
        GatewayPorts = "no";
        PermitTunnel = "no";

        # どの鍵で入られたかを後から追えるように、ログインに使った鍵の指紋を残す。
        LogLevel = "VERBOSE";
      };
    };
    programs.mosh = {
      enable = true;
      # sshdと同じくtailnetにだけ開ける。
      openFirewall = false;
    };
    networking.firewall.interfaces.${config.services.tailscale.interfaceName} =
      config.local.ssh.firewallRule;
    # いずれかの環境が持っている、認証の能力のある鍵を全て受け入れる(`key/holder-module.nix`)。
    # 環境ごとに鍵を発行しても、`key/holders.json`に書けば全てのホストへ行き渡る。
    #
    # sshdはOpenPGPの有効期限を見ないので、`expiry-time`で同じ期限を付ける。
    # 純粋な評価では現在時刻と比べられないので、期限切れの判定はsshdに任せる。
    users.users.${username}.openssh.authorizedKeys.keys =
      let
        # `2031-01-21T06:44:21Z`を`20310121064421Z`にする。
        expiryTime = iso: lib.replaceStrings [ "-" ":" "T" ] [ "" "" "" ] iso;
        authorizedKey =
          key:
          if key.ssh == null then
            throw "認証の能力のある鍵`${key.fingerprint}`にSSHの公開鍵がありません"
          else if key.expires == null then
            key.ssh
          else
            ''expiry-time="${expiryTime key.expires.iso}" ${key.ssh}'';
      in
      map authorizedKey (
        lib.filter (key: key.capabilities.authenticate) config.local.keyHolder.allHeldKeys
      );
  };
}
