# IPv6を先に試すmosh。
#
# moshは既定の`--family=prefer-inet`でIPv4を先に試すので、
# 名前がIPv6とIPv4の両方に解決される相手にもIPv4で繋ぎます。
# `--family=prefer-inet6`を前に足して包み、
# IPv6を先にしてIPv4は予備にします。
# 呼ぶ時に`-4`や`--family`を渡せば、後に書いた方が勝つので上書きできます。
#
# クライアントのスクリプトを包むだけなので、moshをビルドし直さずに`symlinkJoin`で包みます。
{
  mosh,
  makeWrapper,
  runCommand,
  symlinkJoin,
  writeShellScript,
}:
let
  package = symlinkJoin {
    pname = "mosh-prefer-ipv6";
    inherit (mosh) version;
    paths = [ mosh ];
    nativeBuildInputs = [ makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/mosh" --add-flags --family=prefer-inet6
    '';
    passthru.tests.command = commandTest;
    meta = mosh.meta // {
      mainProgram = "mosh";
    };
  };

  # moshはsshの`ProxyCommand`で自分自身を`--family`付きで呼び直して名前を引くので、
  # そこに渡る`--family`が、どのアドレスファミリを先に試すかを決めます。
  # 渡された引数をそのまま出す代わりの`ssh`で、それを確かめます。
  # 代わりの`ssh`はmoshの起動の合図を出さないので、moshは失敗して終わります。
  fakeSsh = writeShellScript "fake-ssh" ''
    printf '%s\n' "$@"
  '';
  commandTest = runCommand "mosh-prefer-ipv6-command-test" { } ''
    proxy_command() {
      ${package}/bin/mosh --ssh=${fakeSsh} "$@" host 2>/dev/null | grep '^ProxyCommand=' || true
    }
    expect_family() {
      local expected=$1
      shift
      local actual
      actual=$(proxy_command "$@")
      if [[ $actual != *" '--family=$expected' --fake-proxy "* ]]; then
        echo "expected --family=$expected for: $*" >&2
        echo "actual: $actual" >&2
        exit 1
      fi
    }

    expect_family prefer-inet6
    expect_family inet -4
    expect_family inet6 -6
    expect_family prefer-inet --family=prefer-inet
    touch "$out"
  '';
in
package
