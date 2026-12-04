{
  lib,
  config,
  username,
  ...
}:
{
  # ssh/moshを受け付けるインタフェースごとに同じポートの組を開けるので、
  # 組を1箇所で定義して各インタフェースはこれを参照する。
  # moshの範囲のような値が複数箇所にあると片方だけ直す漏れが起きやすい。
  #
  # 型は`attrs`ではなくキーを列挙したsubmoduleにする。
  # `nixos/server/ssh.nix`は`networking.firewall.interfaces`へ代入せず、
  # 各キーを個別に読んでnftablesのルールを組み立てる。
  # `attrs`のままキーを増やすと、そちらが黙って無視して、
  # tailnet側では開いているのにLAN側の復旧経路だけが閉じる食い違いが起きる。
  # キーを列挙しておけば、増やした時に消費側を直すまで評価が通らない。
  options.local.ssh.firewallRule = lib.mkOption {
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
      allowedUDPPortRanges = [
        {
          from = 60000;
          to = 60100;
        }
      ];
    };
    description = ''
      ssh/moshを受け付けるために1つのインタフェースへ開けるポートの組。
      `networking.firewall.interfaces.<name>`にそのまま代入できる形で、
      `nixos/server/ssh.nix`は各キーを個別に読んでnftablesのルールを組み立てる。
      キーを増やす時はそちらも直すこと。
    '';
  };

  config = {
    services.openssh = {
      enable = true;
      # ラップトップなどが信頼できないネットワークに接続することもあるため、
      # firewallの開放は全インタフェースではなくtailnetに限定する。
      openFirewall = false;
      # 受け付ける鍵はNixで宣言した`/etc/ssh/authorized_keys.d`のものだけにする。
      # ユーザの権限を奪われても、`~/.ssh/authorized_keys`に鍵を足して居座られないようにする。
      authorizedKeysInHomedir = false;
      # 鍵交換と暗号とMACの一覧は、nixpkgsが選んだ推奨の組に任せて上流の更新に追従する。
      # 自分で一覧を書くと、書き損じがそのまま穴になりやすいため。
      enableRecommendedAlgorithms = true;
      # nixpkgsやOpenSSHの既定値と同じでも、安全性を左右する設定は明示して、
      # このファイルだけで何が許されているかを読めるようにする。
      # 複数の値を取る設定は、拒否するものではなく許すものを列挙する。
      settings = {
        # ログインできるのは通常のユーザだけ。
        AllowUsers = [ username ];
        # `AllowUsers`に無いのでrootは既に入れないが、
        # `/root/.ssh/authorized_keys`に鍵が置かれた場合も含めて明示的に禁止する。
        PermitRootLogin = "no";

        # 認証は公開鍵だけを許す。
        AuthenticationMethods = "publickey";
        PubkeyAuthentication = true;
        # 以下の公開鍵以外の認証は`AuthenticationMethods`で既に通らないが、
        # それぞれ止めていることも設定から読めるようにする。
        # nixpkgsは`PasswordAuthentication`を見て、PAMのsshdからもパスワード認証を外す。
        PasswordAuthentication = false;
        # PAM側がpam_u2fの後にpam_denyで閉じているので実害は無いが、
        # キーボード対話認証も明示的に止める。
        KbdInteractiveAuthentication = false;
        HostbasedAuthentication = false;
        # `authorized_keys`やホームディレクトリを他のユーザが書き換えられる時は鍵を読まない。
        StrictModes = true;

        # ログインした後のセッションに、
        # `~/.ssh/environment`や鍵の`environment=`から`LD_PRELOAD`などを差し込ませない。
        PermitUserEnvironment = false;
        X11Forwarding = false;
        # クライアントがリモートから転送させたポートはloopbackにだけ開き、他のホストに晒さない。
        GatewayPorts = "no";
        # tunデバイスでのVPNのような転送は使わない。
        PermitTunnel = "no";
        # agentとUnixドメインソケットの転送は使い道が無いので止める。
        # ログインすればシェルがあるので自前で中継を立てられ、これらは防御の境界ではない。
        # 使わないものを閉じて、転送を前提にしていないことを設定から読めるようにする。
        #
        # 接続元はどれも同じSSH鍵を自分のagentで使えるので、agentを転送してもらう必要が無い。
        # NixOSのホストはgpg-vaultが鍵を持ち、Termuxは自前のgpg-agentが持つ。
        # 許していても、home-managerのセッション変数が`SSH_AUTH_SOCK`をvaultのソケットへ上書きするので、
        # 転送されたagentは使われない。
        AllowAgentForwarding = false;
        # Unixドメインソケットの転送の主な用途はgpg-agentのソケットの転送だが、
        # gpg-vaultがあるので要らない。
        AllowStreamLocalForwarding = "no";
        # TCPの転送(`AllowTcpForwarding`)は使うことがあるが、許可するとは明示せず上流の既定に任せる。
        # 今の既定は許可で、上流が何かの事情で既定を止めたら、それに合わせて止まってよい。
        #
        # tailnetのfirewallはssh/mosh以外を閉じているので、
        # 他のホストのloopbackにだけ開いている開発サーバを一時的に見る時は`ssh -L`で中継する。
        # 止めるとそのたびにfirewallを開けることになり、かえって外から届く範囲が広がる。
        #
        # 許していても危なくないのは、agentやUnixドメインソケットと同じく、
        # ログインすればシェルから自前で同じ中継を立てられて、防御の境界ではないため。
        # 転送の接続はログインしたユーザの権限で張られ、
        # firewallからはシェルから張った接続と同じに見える。
        # `-R`で開かせるポートは`GatewayPorts`でloopbackに限っているので、他のホストからは届かない。

        # ログインに使った鍵の指紋を残して、どの鍵で入られたかを後から追えるようにする。
        LogLevel = "VERBOSE";
      };
    };
    programs.mosh = {
      enable = true;
      # sshdと同様にtailnetに限定する。
      openFirewall = false;
    };
    # ssh/moshはtailnet越しの接続のみ受け付ける。
    networking.firewall.interfaces.${config.services.tailscale.interfaceName} =
      config.local.ssh.firewallRule;
    users.users.${username}.openssh.authorizedKeys.keys = [
      # 公開鍵は全世界に公開することが前提として設計されているので、dotfilesに含めて問題ない。

      # GPGエージェントから利用できるSSH鍵。
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGYLEhh/AfM0TcAn15SgUcXZGtS3DxE/7xQmuxApawWg openpgp:0x79E75544"
    ];
  };
}
