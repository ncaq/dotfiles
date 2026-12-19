# 本物のpinentryへ人が入力するのと同じ経路で、副鍵の発行と秘密鍵の書き出しができることを確認します。
#
# パッケージのsandwichのテスト(`test/`)は、決まった応答を返すだけの偽のpinentryを使います。
# 本物のpinentryは端末や画面を開いて入力を待つので、そこでは動かせません。
# 端末の名前の渡し方を誤ってcursesのpinentryが端末を開けなくなっても、
# 画面のpinentryが入力を受け取れなくなっても、sandwichのテストは通ったままになります。
#
# ここでは包んだ後のコマンド(`package.nix`の`wrapProgram`)を、以下の環境で動かします。
#
# - cursesのpinentry: tmuxの端末の中で動かし、tmuxからキーを送ります。
#   普段tmuxの中で作業するので、実際の使い方と同じ経路になります
# - Qtのpinentry: Xvfbの画面で動かし、xdotoolからキーを送ります
#
# どちらのpinentryを使うかは引数で指定せず、`DISPLAY`の有無で選ばせます。
# `package.nix`が`PATH`へ足したpinentryが選ばれることも合わせて確かめるためです。
#
# gpg-vaultが全体の`gpg.conf`に書く`no-autostart`も再現します。
# これが効いていても、コマンドが鍵束のagentを自分で起動して動くことを見ます。
#
# systemd-nspawnのコンテナを使います。
# カーネルや起動の過程には関わらないテストなので、QEMUのVMより起動が速いコンテナにしています。
# 実行するnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いてあります。
{ localLib, testers }:
let
  user = "alice";
  # 空白とパーセントも正しく渡ることを確かめるために入れます。
  passphrase = "scratch 100% passphrase";
  # Xvfbの画面の番号。
  display = ":7";
in
testers.runNixOSTest {
  name = "gpg-earendel";

  containers.machine =
    { pkgs, ... }:
    {
      users.users.${user}.isNormalUser = true;
      # pinentryが出す日本語の文を、tmuxの画面から読めるようにします。
      i18n.defaultLocale = "ja_JP.UTF-8";
      # gpg-vaultの`module.nix`が全体に効かせる設定のうち、agentの起動に関わるもの。
      environment.etc."gnupg/gpg.conf".text = ''
        no-autostart
      '';
      environment.systemPackages = [
        pkgs.gpg-earendel
        # 主鍵を作るのと、書き出した秘密鍵を読むのに使います。
        pkgs.gnupg
        pkgs.jq
        pkgs.tmux
        pkgs.xdotool
        # `Xvfb`を持ちます。
        pkgs.xorg-server
      ];
    };

  testScript = localLib.nixosTestScript.fromFile ./nixos-test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = {
      inherit user passphrase display;
    };
  };
}
