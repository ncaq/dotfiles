# pkgs

自作のパッケージです。
`lib/local-packages-overlay.nix`が`lib.packagesFromDirectoryRecursive`で走査して、
全環境で共通のoverlayとしてnixpkgsのトップレベルに生やします。

`pkgs/<名前>.nix`か`pkgs/<名前>/package.nix`を置くだけで、
モジュールからは`pkgs.<名前>`として使え、
flakeの`packages`と`checks`にも加わります。
`flake.nix`やモジュールでパスを指定して`callPackage`する必要はありません。
ホストの設定に合わせた引数を渡したい時は`pkgs.<名前>.override`を使います。

`niks3`のようなnixpkgsに無いflakeのinputは、
overlayが`callPackage`の自動で渡す引数に足しています。
`home-manager`のように、
nixpkgsにあってもinputと版を揃えたいものも同じように足しています。
`homeManagerConfiguration`のように、
パッケージではなくテストがhome-managerのモジュールを評価するための関数も足しています。

Haskellのパッケージは、
overlayが渡す`localHaskellPackages`の`callPackage`で、
cabalファイルの隣の`cabal2nix.nix`を読んで組みます。
`localHaskellPackages`はnixpkgsの`haskellPackages`のhimariを組めるように直したパッケージセットで、
全ての自作パッケージが同じものを共有します。
パッケージごとに`haskellPackages.extend`すると、
himariとその依存をパッケージの数だけ評価し直すことになります。

`cabal2nix.nix`は`nix fmt`がcabalファイルから生成するので、手で書き換えません。
`callCabal2nix`を使わないのは、
評価の時にIFDでcabal2nixを走らせることになり、
キャッシュに無い環境では評価のためだけにGHCを取得してしまうからです。
生成の仕組みは`flake.nix`のtreefmtの設定に書いています。

プログラムをderivationの中から呼んで別のderivationを作る関数は、
`<名前>/builder.nix`として隣に置いて、
使う側が`import`します。

新しく書く時の言語の選び方は`docs/helper-program-language-policy.md`に書いてあります。

## テスト

パッケージの`passthru.tests`に置いたderivationも、
`checks`の`local-package-tests`へ`<名前>-test-<テストの名前>`として束ねられて確かめられます。
`comfyui-ncaq-nodes`のように、
テストを書き換えただけで配るもののstoreパスが変わると困る時に、
`checkPhase`の代わりに使います。

各言語のテストは、
その言語のツールが期待する場所(`<名前>/test`など)に置きます。

テストは、なるべくその言語のテストに書きます。
下のNixOS Testに書くのは、その言語のテストの仕組みだけでは用意しにくい要素が要るものだけです。
実際のsystemdのユニットや、複数のユーザや、マウントが当たります。

シェルスクリプトにはテストスイートを持ち込まず、
`machine-log`のように、コマンドを呼んで結果を比べる`runCommand`を`passthru.tests.command`に置きます。
トピックを分ける時は、
`cdn-ncaq-net-sync`のように`command-<トピック>`という名前の別のderivationにして、
それぞれが空の状態から始まるようにします。

### rootでないと確かめられないテスト

用意しにくい要素が要るテストでも、用意さえ済めば確かめる中身はその言語で書けることがあります。
他のユーザの権限へ落とす場面のように、rootでないと作れない状況のテストがそうです。
その時は、NixOS Testには環境の用意だけをさせて、確かめる中身はその言語のテストに書きます。
NixOS Testは、rootとして走れる環境を用意して、同じテストの実行ファイルを走らせるだけにします。
`trash-empty-stray`がこの形です。

- テストは、rootとして走っていなければ保留にする。
  手元の実行やNixのビルドは一般ユーザとして走るので、そこでは保留になる
- テストの実行ファイルに、保留を失敗に変える引数を持たせる。
  NixOS Testはその引数を付けて走らせるので、環境を用意できていない時に何も確かめないまま通ることがない。
  Nixのビルドは環境変数を消すので、CIかどうかを環境変数で見分けることはできない
- テストの実行ファイルは、配るものとは別のderivationにして`passthru`に置く
- 逆にrootだと成り立たないテストは、保留にせずに、`setpriv`を挟んで一般ユーザとしてコマンドを起動する。
  テストのプロセスの中でuidを変えると、並列に走る他のテストまで落とした権限で走る

テストはプログラムを直に呼ぶので、ユニットの権限の絞り込みを通りません。
絞り込みの中でもプログラムが動くことは、実際のユニットを動かすNixOS Testに残します。

### ユニットごと確かめるテスト

プログラムがsystemdのユニットとの組み合わせで意味を持つ時は、
ユニットを定義するNixOSモジュールもパッケージの隣に置いて、
NixOS Testで実際のユニットを動かします。
ここで言うプログラムはコマンドに限らず、
`gpg-vault`のようにユニットが動かすデーモンへ渡す設定ファイルをまとめたものも含みます。

- `<名前>/package.nix`: プログラム。`passthru.tests.nixos`に`nixos-test.nix`を置く
- `<名前>/module.nix`: プログラムを動かすユニットのNixOSモジュール。
  ホストの構成に依存させず、置き場所のようなホストごとの値はオプションで受け取る
- `<名前>/nixos-test.nix`: `module.nix`だけを読み込んだマシンで確かめるテスト
- `<名前>/nixos-test.py`: そのテストスクリプト。
  Nixの文字列の中には書かない。書き方は`test/README.md`に書いている

ホストの側は、`nixos/core/trash.nix`のように`module.nix`を`imports`に書いて使います。
`importDirModules`は`pkgs/`を走査しないので、ここだけは明示的に読み込みます。

`gpg-vault`のようにユーザの側の設定と組になるものは、
home-managerのモジュールも`<名前>/home-module.nix`として隣に置いて、
`home/core/gpg.nix`のように`imports`に書いて使います。
`home-module.nix`も`nixos-test.nix`の中で確かめます。
overlayが渡す`homeManagerConfiguration`で評価して、
出てきたファイルをテストのマシンの中で適用します。
home-managerの有効化そのものはコンテナの中で動かせないためで、
書き方は`pkgs/gpg-vault/nixos-test.nix`の冒頭に書いています。

モジュールが入力に掛けている型やassertionや、ユニットへ入れる値のように、
モジュールだけで決まるものは、
`<名前>/module.test.nix`に評価のテストとして書けます。
トピックを分ける時は`<名前>/module.<トピック>.test.nix`にします。
`package.nix`のあるディレクトリでもパッケージとしては拾われず、
`test/README.md`に書いている仕組みが`checks`へ集めます。
評価のテストとNixOS Testのどちらに書くかの分け方は、
`test/README.md`の「マシンを動かさずに確かめるもの」に書いています。

テストのマシンは、`nodes`ではなく`containers`に書いて、
QEMUのVMではなくsystemd-nspawnのコンテナで動かします。
ホストをブートしないので数秒で終わります。
カーネルや起動の過程に関わるものを確かめる時だけ`nodes`にします。
コンテナのテストを実行するnix-daemonに要る設定は、
`nixos/core/nix-daemon.nix`に書いています。

## 制約

置くだけで拾われる裏返しとして、
以下の制約があります。

- `pkgs/`直下の`.nix`は全てパッケージとして`callPackage`されるので、補助のファイルは直下に置けない
- `package.nix`を持つディレクトリでは、他の`.nix`は拾われない
- `package.nix`を持たないサブディレクトリは入れ子の属性集合になり、flakeの`packages`と`checks`では扱えない
- `callPackage`で包むと`.override`が変わって困るもの(`nixos/core/kernel-overlays.nix`のカーネル)は、使う側のoverlayに直接書く

overlayは`prev`を見ずに上書きするので、
nixpkgsと同じ名前のパッケージを置くとnixpkgsの中の依存まで差し替わります。
`checks`の`local-packages-name-collision`が衝突を検出するので、
落ちたらnixpkgsの方へ移行するか名前を変えるかを決めます。

`flake.nix`の`localPackages`には、
CIで確かめる時だけの例外があります。
`plamo-translate-cli`はラッパの検査の分岐を通すためにモデルの名前を渡します。
