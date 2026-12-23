# MuseのVMからtailnetのマシンへ届くためのHTTP CONNECTヘルパ。
#
# VMの外への直接のTCP接続はプロキシに阻まれるので、
# sshの`ProxyCommand`として`muse-tunnel-connect %h %p`の形で使い、
# ランタイムのtailnet用プロキシへCONNECTしてトンネルを開きます。
# プロキシの認証情報は環境変数`HTTPS_PROXY`から読み、表示しません。
{
  lib,
  haskell,
  localHaskellPackages,
}:
let
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./muse-tunnel-connect.cabal
      ./app
      ./src
      ./test
    ];
  };
  package = haskell.lib.compose.overrideCabal { src = source; } (
    localHaskellPackages.callPackage ./cabal2nix.nix { }
  );
in
lib.pipe package [
  # MuseのクロージャへGHCを持ち込まない。
  haskell.lib.compose.justStaticExecutables
]
