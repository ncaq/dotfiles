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
- `hardware/`: 実機のハードウェアやファームウェアを直接扱う設定。コンテナやWSLでは動かない
- `host/`: ホストごとの設定
- `isolate/`: コンテナとmicroVMを種類を問わずに扱う設定。出口の制限やログの受け取りやアドレスの割り当て
- `kernel/`: 実機のカーネルの機能を直接扱う設定。コンテナやWSLでは動かない
- `laptop/`: ラップトップPCに固有の設定。据え置きのデスクトップPCには適用しない
- `microvm/`: microVMを動かすホスト向けの、全てのmicroVMに共通の設定。microvm.nixのホストモジュールもここで取り込む
- `ollama/`: Ollamaを動かすホスト向けの設定
- `server/`: サーバに固有の設定。クライアントPCには適用しない
- `wsl/`: WSL2環境専用の設定

## 層の前提

層は、前提にする層を`prerequisite.nix`でimportします。
ホストがある層を読み込むと、その前提の層も辿って読み込まれます。
今の前提は以下の通りです。

- `kernel/`、`wsl/`: `core/`
- `hardware/`、`isolate/`: `kernel/`
- `client/`、`server/`: `hardware/`
- `desktop/`、`laptop/`、`gaming/`: `client/`
- `container/`、`microvm/`: `isolate/`
- `ollama/`: `container/`。OllamaをNixOS Containerの中で動かすため

ホストの`host/<名前>.nix`には、前提から辿れない層だけを書きます。
例えばbulletは`desktop/`と`gaming/`と`ollama/`だけを書き、
`client/`や`hardware/`や`kernel/`や`container/`はそこから読み込まれます。
同じ層を複数の経路でimportしても、
NixOSのモジュールシステムはパスが同じモジュールを1つにまとめるので、
重複して読み込まれることはありません。

前提は層の名前の通りの意味の関係だけにします。
ある層が別の層のオプションを読むからといって、それだけで前提にはしません。
前提を足すと、その層を読み込む全てのホストに前提の層が入るためです。

WSLのホストが読み込むのは`core/`と`wsl/`だけです。
NixOS Containerのゲストとして動くホスト(ynspise)が読み込むのは`core/`だけです。
コンテナやWSLでは動かないものは、何を直接扱うかで`kernel/`と`hardware/`に分けます。

- `kernel/`: binfmt_misc、カーネルの設定、マウントオプション、zram、btrfsのスナップショットや重複排除など
- `hardware/`: ブートローダとEFI変数、ファームウェアの更新、ディスクのSMART、TPM、Bluetooth、
  YubiKey、物理NICを管理するNetworkManagerとその上の名前解決やmDNSなど

ハードウェアを扱うホストは実機のカーネルの上で動くので、`hardware/`は`kernel/`を前提にします。
コンテナやmicroVMを動かすホストに要るのはカーネルの機能なので、`isolate/`は`kernel/`だけを前提にします。
どちらにも依らずにゲストでも要るものは`core/`に置きます。

`client/`か`server/`を、前提を辿って間接的に読み込むホストも含めて、
`flake.nix`の`hostInfo`にも`client = true`か`server = true`を書きます。
ゲストとして動くホストには`container = true`を書きます。

## コンテナとmicroVM

個々のコンテナとmicroVMの定義には、そのマシンに固有のことだけを書きます。
コンテナの定義の定型は`container/template.nix`が生成します。
コンテナとmicroVMを種類を問わずに扱う仕組みは`isolate/machines.nix`にあります。

コンテナへ秘密情報を渡す時は、
`extraFlags`の`--load-credential`でコンテナのPID 1へ渡します。
nspawnがホストのrootとして読んで渡すので、
UIDの対応付けやbind mountの権限に依らずに、
ホスト側のファイルをroot専用のままにできます。
環境変数で受け取るサービスは、
`EnvironmentFile`で`/run/credentials/@system/<名前>`を直接読みます。
このディレクトリはコンテナの中でもroot専用なので、
サービスのユーザを含む他のプロセスからは読めません。
`LoadCredential`と`%d`を組み合わせないのは、
systemdがサービス個別のcredentialを用意するより前に`EnvironmentFile`を読むからです。
