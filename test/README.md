# test

Nixで書いたテストのうち、
実装のファイルに書けないものと、
テストを集める仕組みを置いています。
1つのファイルには1つのトピックだけを書きます。

- `collect-nix-tests.nix`: 実装の隣に置いたテスト(`*.test.nix`)を集める仕組み。
  実装のファイルに書けない評価のテストと、モジュールだけを動かすNixOS Testを集める
- `nixos-boot/`: ホストごとにNixOSの構成をVMでブートするテスト(`testNixosBoot`)。
  `script/`はブート後に確かめるトピック、
  `vm/`はテストVMで動かないものを無効化したりモックにしたりするモジュール
- `python-pyright.nix`: リポジトリ内のPythonをpyrightで型検査するチェック。
  NixOS Testのテストスクリプトも対象に入る

各言語のパッケージのテスト(`pkgs/*/test`など)は、
その言語のツールが期待する場所に置いたままにします。

## ブートテストに書くものとパッケージのテストに書くもの

ホストの構成に依らずに確かめられる振る舞いは、
`nixos-boot/`ではなく、
確かめるモジュールだけを読み込んだマシンで動かすNixOS Testに書きます。
マシンは`nodes`ではなく`containers`に書いて、
QEMUのVMではなくsystemd-nspawnのコンテナで動かします。
ホストをブートしないので数秒で終わり、
ブートテストでは起こせない状態(GCが動いている最中など)も作れます。
カーネルや起動の過程に関わるものを確かめる時だけ`nodes`にします。
コンテナのテストを動かすnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いています。

- コマンドを持つものは、パッケージのテスト(`pkgs/<名前>/nixos-test.nix`)。
  コマンドとそれを動かすユニットを`pkgs/<名前>`に揃えます。
  書き方と、NixOS Testに書くものの分け方は`pkgs/README.md`に書いています
- コマンドを持たないモジュールは、モジュールの隣の`.test.nix`。
  `nixos/core/caddy.test.nix`のように、`testers.runNixOSTest`のderivationを返します。
  下の評価のテストと同じく`collect-nix-tests.nix`が集めます

`nixos-boot/`に書くのは、実機の構成を組み上げた結果を見るものだけです。

- 実機のルールセットやユニットの並びのように、複数のモジュールの合成で決まるもの
- 実機のコンテナやmicroVMを実際に起動して確かめるもの
- パッケージのテストで見た振る舞いが、実機の置き場所や名前で繋がっていること

## テストスクリプトは`.py`に書く

NixOS TestのテストスクリプトのPythonは、
Nixの文字列の中には書かずに、隣の`.py`のファイルに書きます。
Nixの文字列の中に書くと、エディタの補完も、ruffとpyrightも当たらないからです。

- `nixos/core/caddy.test.nix`のテストスクリプトは`nixos/core/caddy.test.py`
- `pkgs/<名前>/nixos-test.nix`のテストスクリプトは`pkgs/<名前>/nixos-test.py`
- `nixos-boot/script/<トピック>.nix`のテストスクリプトは`nixos-boot/script/<トピック>.py`

`.py`は`test`という関数を定義して、
マシンもNixの値も引数として受け取ります。
Nixの側は`localLib.nixosTestScript.fromFile`で読み込んで、渡す引数を書きます。
書き方と、この形にしている理由は`lib/nixos-test-script.nix`に書いています。

`.py`は以下の検査を受けます。

- `nix fmt`のruffによるフォーマットとlint
- `checks`の`pyright`による型検査。
  エディタでも、`.envrc`が張る`typecheck`と同じ`pyrightconfig.json`が効きます
- test driverがビルドの時に行う、tyによる型検査とruffによるlint

テストのマシンの中で動かすPythonのプログラムも、
`nixos-boot/script/build-egress.udp-probe.py`のように`.py`に書いて、
Nixの側は`builtins.readFile`で読み込みます。
他の`.py`を`import`するプログラムは、
`nixos-boot/home-assistant-probe.nix`のように、
`lib.fileset.toSource`で`import`する先と同じディレクトリに置いて動かします。

## マシンを動かさずに確かめるもの

ユニットへ書く値や設定ファイルの中身のように、
構成を評価した結果だけで決まるものは、
テストスクリプトのPythonにせずにNixの`assert`で確かめます。
評価の時点で落ちるので、マシンの起動を待たずに気付けます。
どこに書くかは、何を評価すれば決まるかで分けます。

- モジュールだけで決まるものは、下の`.test.nix`に書きます。
  `pkgs/nix-store-maintenance/module.test.nix`のように、
  モジュールだけを`lib.evalModules`で読み込みます
- nixpkgsやhome-managerのモジュールと合成した結果で決まるものは、
  モジュールだけを動かすNixOS Testの中に書きます。
  `.test.nix`は参照先のオプションをスタブにするので、上流の定義が見えないからです。
  `pkgs/nix-store-maintenance/nixos-test.nix`のように、
  `testScript`を`{ containers, ... }:`を受け取る関数にして、
  テストのマシンの構成を`containers.machine`から読みます
- 実機の構成で決まるものは、ブートテストの`script/`に書きます。
  `nixos-boot/script/machine-ipv6.nix`のように、
  受け取った実機の`config`を読みます

NixOS Testとブートテストでは、`test`へ渡す引数を返す前に`assert`を並べます。

テストスクリプトが使うだけの値も同じ構成から引いて、`test`の引数として渡します。
マシンの中のファイルへ書き出してPythonで読み直すことはしません。

systemdが読み取った後の値や、実際に読み込まれたルールセットのように、
動かして初めて分かるものはPythonに残します。

## 実装のファイルに書くテスト

評価時にしか走らない純粋なNixのテストは、
実装のファイルの末尾に`assert`としてそのまま書きます。
`lib/parse-ipv6.nix`のように、
実装を`let`で束縛して、
`assert`を並べた後に実装を返します。
ファイルを読み込むたびに表明が走るので、
使っているホストの評価がそのままテストになります。
`lib`を受け取らないファイルでは`assert 条件 || throw "メッセージ";`と書きます。

トピックが複数ある時は、
`nixos/host/bullet/comfyui/workflow/lib/builder.nix`のように、
トピックごとの`let ... in assert ...; true`を`tests`の属性として並べて、
まとめて`assert`します。
トピックごとに束縛の名前が分かれるので、
入力の名前が重なりません。

## `.test.nix`に分けるテスト

実装のファイルに書けないのは、
モジュール自身を`lib.evalModules`で読み込むテストだけです。
モジュールのファイルの中に書くと、
テストが読み込んだ自分自身の中でまたテストが走って無限再帰になります。
そのテストは隣に`.test.nix`で終わる名前のファイルとして置きます。
リポジトリのどこに置いても`collect-nix-tests.nix`が集めて、
1ファイルが`checks`の1つの`nix-test-*`になります。

- `nixos/isolate/machine-mapping.nix`のテストは`nixos/isolate/machine-mapping.test.nix`
- トピックを分ける時は`nixos/container/socket-activation.exec-start.test.nix`のように`<実装の名前>.<トピック>.test.nix`
- `importDirModules`は`.test.nix`をモジュールとして読まない

モジュールが参照する他のオプションは、テストの中で最小の形のスタブにします。
`systemd.services.<name>`のようにまとめて`anything`で受けるスタブでも、
`preStart`のようにパッケージを文字列へ埋め込むものは個別のオプションに分けます。
分けておけば読まない限り評価されないので、
他の値を確かめるだけのテストがパッケージを要求しません。
