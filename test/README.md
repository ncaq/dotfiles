# test

Nixで書いたテストのうち、
実装のファイルに書けないものと、
テストを集める仕組みを置いています。
1つのファイルには1つのトピックだけを書きます。

- `collect-nix-tests.nix`: 実装の隣に置いたテスト(`*.test.nix`)を集める仕組み。
  実装のファイルに書けない評価のテストと、モジュールや実機の構成の一部を実際に動かすテストを集める
- `nixos-boot/`: ホストごとにNixOSの構成をVMでブートするテスト(`testNixosBoot`)。
  `script/`はブート後に確かめるトピック、
  `vm/`はテストVMで動かないものを無効化したりモックにしたりするモジュール
- `python-pyright.nix`: リポジトリ内のPythonをpyrightで型検査するチェック。
  NixOS Testのテストスクリプトも対象に入る
- `support/`: 複数のテストスクリプトが`import`するPythonのモジュール

各言語のパッケージのテスト(`pkgs/*/test`など)は、
その言語のツールが期待する場所に置いたままにします。

## どこに書くか

ブートテストは最後の手段です。
ホストを丸ごと評価してVMでブートするので重く、
1つのトピックが遅いだけでCI全体の時間が伸びます。
以下を上から順に当てはめて、最初に合ったものに書きます。

- 構成を評価した結果だけで決まるもの。Nixの`assert`にする
- プログラムを動かせば分かり、マシンが要らないもの。
  `runCommand`を受け取る`.test.nix`にして、ビルドの中で動かす
- systemdのユニットやネットワークやfirewallが要るもの。
  `testers`を受け取る`.test.nix`か`pkgs/<名前>/nixos-test.nix`にして、systemd-nspawnのコンテナで動かす
- 実機の構成を全て組み上げて起動しないと分からないもの。ブートテストにする

### Nixの`assert`にするもの

ユニットへ書く値や設定ファイルの中身やnftablesのルールのように、
構成を評価した結果だけで決まるものは、
マシンを動かすテストのPythonにせずにNixの`assert`で確かめます。
評価の時点で落ちるので、マシンの起動を待たずに気付けます。
何を評価すれば決まるかで、書く場所を分けます。

- 1つのファイルの純粋な値だけで決まるもの。実装のファイルの末尾に書く
- モジュールだけで決まるもの。
  `pkgs/nix-store-maintenance/module.test.nix`のように、
  モジュールだけを`lib.evalModules`で読み込む`.test.nix`に書く
- そのモジュールを読み込む全てのホストで成り立つべきもの。
  モジュールの`assertions`に書く。
  `nixos/container/nosuid.nix`のように判定に手順のある検査には、落ちることを確かめる`.test.nix`も付ける
- 特定のホストの構成を組み立てた結果で決まるもの。
  `nixos/host/seminar/lan.test.nix`のように、ホストを受け取る`.test.nix`に書く
- nixpkgsのモジュールと合成した結果で決まり、マシンも動かすもの。
  `pkgs/nix-store-maintenance/nixos-test.nix`のように、
  `testScript`を`{ containers, ... }:`を受け取る関数にして、
  引数を返す前に`assert`を並べる

nftablesのルールは、`localLib.nftablesRules`で単語に分けてから比べます。

systemdが読み取った後の値のように、動かして初めて分かるものは対象外です。

### コンテナで動かすもの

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
  `nixos/core/caddy.test.nix`のように、確かめるモジュールだけを読み込んだマシンで動かします
- 実機の構成の一部だけで決まるものも、モジュールの隣の`.test.nix`。
  下の方法で、その一部だけを実機の構成から取り出します

実機の構成から取り出す時は、値を書き写さずに、受け取ったホストの構成から引きます。

- コンテナの中身は`localLib.containerDefinitions`で取り出して、テストのマシンの`imports`に渡します。
  `nixos/host/seminar/postgresql.test.nix`がこの形です。
  nspawnの中でさらにコンテナは起動できませんが、
  コンテナの中身をテストのマシンそのものにすれば動かせます
- nftablesのテーブルは、`networking.nftables.tables.<名前>`の`family`と`content`をそのまま渡します。
  `nixos/host/seminar/tailnet-only-proxy.test.nix`がこの形です

コンテナのテストでは以下のことができません。

- `sudo`のようなsetuidのプログラムと、ACLや拡張属性。Nixのサンドボックスが塞いでいます
- PAMを使う`runuser`や`su`。`setpriv`を使います
- 65536以上のUIDを使うこと
- コンテナやmicroVMを中で起動すること

### ブートテストにするもの

`nixos-boot/`に書くのは、実機の構成を組み上げて起動した結果を見るものだけです。

- ホストとコンテナとmicroVMの境界を越えるもの。
  ユーザ名前空間を越えるbind mountやD-Busの認証、vsockの通知とログなど
- 他のユニットとの兼ね合いで決まるもの。ポートの衝突など
- 宣言したものが起動した後に揃っていること。nftablesのテーブルなど

境界の片側だけで決まる振る舞いは、上のどれかに分けて書きます。
例えばHome Assistantは、
コンテナの中の振る舞いを`nixos/host/seminar/home-assistant`の`.test.nix`で見て、
ブートテストではホストと繋がることだけを見ています。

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
テストスクリプトが使うだけの値も、確かめる構成から引いて引数として渡します。
マシンの中のファイルへ書き出してPythonで読み直すことはしません。
書き方と、この形にしている理由は`lib/nixos-test-script.nix`に書いています。

`.py`は以下の検査を受けます。

- `nix fmt`のruffによるフォーマットとlint
- `checks`の`pyright`による型検査。
  エディタでも、`.envrc`が張る`typecheck`と同じ`pyrightconfig.json`が効きます
- test driverがビルドの時に行う、tyによる型検査とruffによるlint

### Pythonのプログラム同士をNixで繋がない

テストスクリプトから使うPythonの処理は、
コマンドにしてNixの引数でパスを渡すのではなく、
テストスクリプトのトップレベルの関数にします。
パスを渡すと、呼び出しの引数と結果が文字列になって型検査が効かず、
どこから何が呼ばれるかも追えなくなるからです。
複数のテストスクリプトで使う処理は`support/`に置いて`import`します。

HTTPやTCPやUDPの通信も、`curl`や`nc`を呼ばずに標準ライブラリで書きます。
コンテナのテストでは、`support/nspawn_network.py`の`network_of`の中で作ったソケットが、
コンテナの中から繋いだものになります。
待ち受けるのを待つだけなら、test driverの`wait_for_open_port`を使います。

ファイルの読み書きも、`cat`や`printf`を呼ばずに`pathlib`で書きます。
コンテナのテストでは、`support/nspawn_filesystem.py`の`path_in`が、
コンテナの中のファイルをtest driverから開けるパスにします。
他のユーザの権限で読み書きすることに意味がある時は、マシンの中のコマンドを使います。

PostgreSQLへの問い合わせも、`psql`へSQLを文字列で渡さずに、
本番のアプリも使うpsycopgで書きます。
コンテナのテストでは、`support/nspawn_postgresql.py`の`connect_as`が、
コンテナの中のソケットへ、指定したユーザのプロセスとして繋ぎます。

マシンの中でしか動かせないコマンドの出力も、
なるべく`grep`や`jq`へ繋がずに、受け取ってからPythonで読みます。
systemdのユニットのプロパティは、test driverの`get_unit_property`で読みます。

Pythonで読んだ値が変わるのを待つ時は、ループを書かずに、
`support/polling.py`の`wait_for`を使います。

例外は、テストスクリプトのPythonでは動かせないものだけです。

- Home AssistantのPythonの環境のように、別のPythonの環境が要るもの。
  マシンが要らなければ、`nixos/host/seminar/home-assistant/test/probe.nix`のようにビルドの中で動かします。
  他の`.py`を`import`する時は、
  `lib.fileset.toSource`で`import`する先と同じディレクトリに置きます
- ブートテストや`nodes`のテストのように、VMの中で動かす必要があるもの。
  VMのネットワークとファイルには、test driverから直に触れません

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

実装のファイルに書けないテストは、隣に`.test.nix`で終わる名前のファイルとして置きます。
モジュール自身を`lib.evalModules`で読み込むテストは、
モジュールのファイルの中に書くと、
テストが読み込んだ自分自身の中でまたテストが走って無限再帰になります。
リポジトリのどこに置いても`collect-nix-tests.nix`が集めて、
1ファイルが`checks`の1つの`nix-test-*`になります。
受け取れる引数もそこに書いています。

- `nixos/isolate/machine-mapping.nix`のテストは`nixos/isolate/machine-mapping.test.nix`
- トピックを分ける時は`nixos/container/socket-activation.exec-start.test.nix`のように`<実装の名前>.<トピック>.test.nix`
- `importDirModules`は`.test.nix`をモジュールとして読まない
- 複数の`.test.nix`が使う補助のファイルは、`nixos/host/seminar/home-assistant/test`のように、
  `default.nix`を持たないサブディレクトリに置く。`importDirModules`に読まれない

`lib.evalModules`で読み込む時、
モジュールが参照する他のオプションは、テストの中で最小の形のスタブにします。
`systemd.services.<name>`のようにまとめて`anything`で受けるスタブでも、
`preStart`のようにパッケージを文字列へ埋め込むものは個別のオプションに分けます。
分けておけば読まない限り評価されないので、
他の値を確かめるだけのテストがパッケージを要求しません。
