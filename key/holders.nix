/**
  鍵の秘密鍵を持っている環境(holder)ごとに、持っている鍵とその能力を引く。

  型: { holderNames, keysOf, capabilitiesOf, signerFor }

  同じディレクトリの`holders.json`と`*-public-key.json`を読んで、
  `mk-holders.nix`に渡したもの。
  引き方と、失効や重複の扱いは`mk-holders.nix`に書いている。

  モジュールからは直接読まずに、
  `holder-module.nix`の`local.keyHolder`オプションを通して使う。

  # 何をどこに書くか

  `holders.json`には、どのholderがどの鍵を持っているかだけを、鍵のフィンガープリントで書く。
  鍵の能力や失効の状態は書かずに、
  同じディレクトリの`*-public-key.json`とフィンガープリントで突き合わせて求める。
  `*-public-key.json`は`gpg-earendel`が公開鍵から生成したものなので、
  同じことを手で二重に書いて食い違うのを避けるため。

  主鍵か副鍵か、どの証明書の鍵かは問わない。
  自分の主鍵はオフラインに置いているが、
  独立した主鍵を持つ環境(`key/README.md`)は環境の中に主鍵を置いて、`holders.json`にも主鍵を書く。
  主鍵をどこに置くかは証明書ごとの運用なので、
  ファイルの形には焼き付けない。
  主鍵を持っていても、その証明書の副鍵まで持っているとは見なさない。
  副鍵の秘密鍵は別々に配れるので、持っている鍵は1つずつ書く。

  # holderの名前

  NixOSのホストは`networking.hostName`をそのまま使う。
  ホストでない環境(home-managerだけで入れる環境など)は、
  その構成の側に名前を静的に書く。
  決め方は`holder-module.nix`に書いている。

  # `default.nix`から分けている理由

  `default.nix`は1つの証明書の識別子を並べたもので、多くのモジュールが読んでいる。
  holderの表は複数の証明書をまたぎ、それらと独立して変わるので、
  使う側だけが読み込めるように分けている。
*/
let
  mkHolders = import ./mk-holders.nix;

  hasSuffix =
    suffix: string:
    let
      stringLength = builtins.stringLength string;
      suffixLength = builtins.stringLength suffix;
    in
    stringLength >= suffixLength
    && builtins.substring (stringLength - suffixLength) suffixLength string == suffix;

  readJson = path: builtins.fromJSON (builtins.readFile path);

  publicKeyFiles = builtins.filter (name: hasSuffix "-public-key.json" name) (
    builtins.attrNames (builtins.readDir ./.)
  );
in
mkHolders {
  certificates = builtins.concatMap (name: (readJson (./. + "/${name}")).certificates) publicKeyFiles;
  inherit ((readJson ./holders.json)) holders;
}
