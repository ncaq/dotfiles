# nixos

NixOSのシステム設定です。
`configuration.nix`がエントリポイントで`core/`をimportします。
ホストごとの設定(`host/<名前>.nix`)が、
必要な層を選んでimportします。
`mk-nixos-system.nix`は、
`flake.nix`がこれらからホストの構成を組み立てるための関数です。

- `client/`: 人が直接操作するクライアントPC向けのGUIなどの設定。サーバには適用しない
- `container/`: NixOS Containerを動かすホスト向けの、全てのコンテナに共通の設定
- `core/`: 全てのNixOSホストに共通の設定
- `desktop/`: 据え置きのデスクトップPCに固有の設定。ラップトップPCには適用しない
- `gaming/`: ゲームをするホスト向けの設定
- `host/`: ホストごとの設定
- `isolate/`: コンテナとmicroVMを種類を問わずに扱う設定。出口の制限やログの受け取りやアドレスの割り当て
- `laptop/`: ラップトップPCに固有の設定。据え置きのデスクトップPCには適用しない
- `microvm/`: microVMを動かすホスト向けの、全てのmicroVMに共通の設定。microvm.nixのホストモジュールもここで取り込む
- `native-linux/`: ネイティブLinux環境(WSLではない)の設定
- `ollama/`: Ollamaを動かすホスト向けの設定
- `server/`: サーバに固有の設定。クライアントPCには適用しない
- `wsl/`: WSL2環境専用の設定

## 層の前提

層は、前提にする層を`prerequisite.nix`でimportします。
ホストがある層を読み込むと、その前提の層も辿って読み込まれます。
今の前提は以下の通りです。

- `native-linux/`、`wsl/`: `core/`
- `client/`、`server/`、`isolate/`: `native-linux/`
- `desktop/`、`laptop/`、`gaming/`: `client/`
- `container/`、`microvm/`: `isolate/`
- `ollama/`: `container/`。OllamaをNixOS Containerの中で動かすため

ホストの`host/<名前>.nix`には、前提から辿れない層だけを書きます。
例えばbulletは`desktop/`と`gaming/`と`ollama/`だけを書き、
`client/`や`native-linux/`や`container/`はそこから読み込まれます。
同じ層を複数の経路でimportしても、
NixOSのモジュールシステムはパスが同じモジュールを1つにまとめるので、
重複して読み込まれることはありません。

前提は層の名前の通りの意味の関係だけにします。
ある層が別の層のオプションを読むからといって、それだけで前提にはしません。
前提を足すと、その層を読み込む全てのホストに前提の層が入るためです。

WSLのホストが読み込むのは`core/`と`wsl/`だけです。
NixOS Containerのゲストとして動くホスト(ynspise)が読み込むのは`core/`だけです。
`native-linux/`には、実機のカーネルやハードウェアやブートローダを前提にするものを置きます。
それらに依らずにゲストでも要るものは`core/`に置きます。
`client/`か`server/`を、前提を辿って間接的に読み込むホストも含めて、
`flake.nix`の`hostInfo`にも`client = true`か`server = true`を書きます。
ゲストとして動くホストには`container = true`を書きます。
home-managerは`client`を見てGUIの設定を読み込みます。

## コンテナとmicroVM

NixOS Containerの定義の定型は、
`container/template.nix`が既定値と`containers.<name>.local`の宣言から生成します。
個々のコンテナの定義には、そのコンテナに固有のことだけを書きます。
microVMも同じく、全てのmicroVMに共通の設定は`microvm/`に置き、
個々のmicroVMの定義にはそのmicroVMに固有のことだけを書きます。
コンテナとmicroVMで共用する出口の制限やログの受け取りやアドレスの割り当ては`isolate/`にあり、
種類を問わずに扱うために`local.machines`の一覧だけを読みます。
コンテナとmicroVMの層は、それぞれ自分のマシンをその一覧に登録します。
仕組みは`isolate/machines.nix`に書いてあります。

## ディレクトリの読み込み

各ディレクトリの`default.nix`は`importDirModules`で中の`.nix`を全て読み込むので、
ファイルを足すだけで有効になります。
仕組みは`lib/import-dir-modules.nix`に書いてあります。
