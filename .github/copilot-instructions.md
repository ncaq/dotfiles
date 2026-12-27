# 出力設定

## 言語

AIは人間に話すときは日本語を使ってください。

しかし既存のコードのコメントなどが日本語ではない場合は、
コメント等は既存の言語に合わせてください。

## 記号

ASCIIに対応する全角形(Fullwidth Forms)は使用禁止。

具体的には以下のような文字は右のように変換してください:

- 全角括弧 `（）` → 半角 `()`
- 全角コロン `：` → 半角 `:`
- 全角カンマ `，` → 半角 `,`
- 全角数字 `０-９` → 半角 `0-9`

# Nix

## モジュールは置くだけで読み込まれる

各ディレクトリの`default.nix`は以下の形で、
同じディレクトリの`.nix`ファイルと、
`default.nix`を持つサブディレクトリを全て読み込みます。

```nix
{ importDirModules, ... }:
{ imports = importDirModules ./.; }
```

新しいモジュールはファイルを置くだけで有効になります。
一貫性のため`default.nix`はなるべくこの形だけにして、
モジュールが他のモジュールを明示的にimportするのは避けます。

例外として、`nixos/`の層は前提にする層を`prerequisite.nix`でimportします。
ホストには前提から辿れない層だけを書きます。
詳しくは`nixos/README.md`に書いています。

何が除外されるかなどの詳しい動作は`lib/import-dir-modules.nix`に書いています。

## `lib/`の定義は`localLib`で受け取る

`lib/`の定義は`lib/default.nix`が1つの属性集合にまとめて、
モジュールやパッケージやテストへ`localLib`という引数で配っています。
相対パスで`import`せずに、
`{ localLib, ... }:`で受け取って`localLib.tailnet`のように使います。

`lib/`にファイルを足したら`lib/default.nix`にも1行足します。

# home-manager

## Termux

### systemd

Termux環境ではsystemdが利用できません。
しかしサービスを有効にする設定を書いても、
インストール時には単にスキップされるだけでエラーにはなりません。

なのでTermux環境であることを検出して条件分岐をすることは必須ではありません。

# 使用する技術スタックやライブラリ

環境構築には[Nix Flakes](https://wiki.nixos.org/wiki/Flakes/ja)を利用しています。

# 利用環境

基本的にOSにはNixOSの最新安定版を使っています。
もしくは他のOSの上にNixパッケージマネージャを使っています。

# 設計原則

## 宣言的ファースト

手動の設定手順は避けて、
なるべく宣言的な方法を使います。

命令的なソリューションを受け入れるのではなく、
宣言的なワークアラウンドを優先してください。

## 既存モジュール調査優先

カスタムアプローチを実装する前に、
既存のNixOSモジュールやnixpkgsのオプション、
コミュニティソリューションを調査してください。

## stableを優先

`flake.nix`の`inputs`では、

```nix
nixpkgs.url = "github:NixOS/nixpkgs/nixos-xx.yy";
nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
```

のようにstableとunstableのチャンネルの両方を指定しています。

unstableも有効にしている理由はいくつかあります。

Claude Codeなどのコーディングエージェントはあまりにも更新が早く、
サーバも最新バージョンのクライアントを要求してくることがあります。

そのような最新版に近いバージョンを使わないことで多大な不便が生じるパッケージは、
例外的にunstableからインストールしたいです。

もう一つはstableにまだ入っていなかったり、
stableのバージョンが自分の求める機能を提供していないパッケージを使う場合です。

そのような理由がない限りは、
unstableではなくstableを優先してください。

## 並列度は全力にする

作業途中のジョブでは並列度をCPUコアを完全に使う設定にしましょう。

CPUはスケジューラが割り当てをするので、
取り合ってもあまり問題のないリソースだからです。
作業が高速になることを好みます。

ずっと起動しているデーモンを設定する場合は別の話で、
全体のリソースを考える必要があります。

## btrfs上では明示的な可逆圧縮は不要

btrfsのマウントディスクは全てファイルシステムレベルのzstd圧縮を有効にしているので、
途中でファイルをzstdなどで可逆圧縮するステップは不要です。

WSL2の環境でbtrfsじゃないとか、
ネットワークの外部に持ち出すなどの場合は必要になることがあるかもしれません。

非可逆圧縮は別の話です。

## センシティブではない情報はテレメトリに渡す

知識は自由であるべきなので、
利用するソフトウェアが既定で送るテレメトリはわざわざ無効化せず、
開発に貢献します。
積極的に有効化して回るわけではなく、
無効にするのもセンシティブな情報が含まれる場合だけです。

何をセンシティブとみなすかは`docs/telemetry-policy.md`に書いています。

## IPv6に対応させて優先する

自分で構成するものは、
制約が無い限りIPv6に対応させて、
IPv6とIPv4の両方が使える時はIPv6が優先されるようにします。
IPv6に対応していてIPv6が優先されるなら、
IPv4にも対応させて構いません。
IPv4を排除することは目的にしません。

詳しい方針は`docs/ip-version-policy.md`に書いています。

## nftablesをネイティブに使う

ファイアウォールやNATのルールは、
なるべくnftablesでネイティブに書きます。
`iptables`や`ip6tables`のコマンドを呼んだり、
`networking.firewall.extraCommands`のようなiptablesのバックエンド向けの設定項目を使ったりはせずに、
`networking.nftables.tables`や`networking.firewall.extraInputRules`のようなnftablesの設定を使います。

ホストもNixOSコンテナもmicroVMもバックエンドをnftablesにしています。
nftablesを前提にした書き方の注意は`nixos/core/nftables.nix`に書いています。

## SSDは空き容量を保って使う

SSDの上のファイルシステムは容量の10%以上を必ず空けておき、
普段は15%以上空いている状態を保ちます。
自動で容量を増やしていくものには、
自動で空きを取り戻す仕組みを組にします。

詳しい方針は`docs/ssd-policy.md`に書いています。

## VRAMは最低限の空きだけ残して使い切る

GPUで推論するモデルは全層がVRAMに載るものを選び、
デスクトップを最低限操作できるように0.5GiB前後の空きだけを残します。
それより多くの空きを残すことより、生成速度と品質を優先します。

詳しい方針は`docs/vram-policy.md`に書いています。

## 補助プログラムの言語の選び方

`pkgs`などに自作の補助プログラムを新しく書く時の言語は、
以下を上から順に当てはめて最初に合ったものにします。

- 問題を明らかに手っ取り早く解決できる優れたライブラリがあり、それをスムーズに使えるなら、その言語
- 書くものが属するエコシステムが特定の言語に寄っているなら、その言語
- 非常に単純な処理ならシェルスクリプト
- レイテンシが重要ならRust
- 特に理由が無ければHaskell

それぞれの基準の詳しい意味は`docs/helper-program-language-policy.md`に書いています。

# 重要コマンド

## フォーマット

`nix fmt`でフォーマットとリントを実行できます。

```console
nix fmt
```

[nix-tasuke](https://github.com/ncaq/konoka/tree/master/plugins/nix-tasuke)プラグインにより、
Claudeの応答完了時にStopフックで`nix fmt`が自動実行されます。
ファイルの差分が出ることがあります。

## 統合チェックは`./check.sh`を使う

統合チェックを実行する時は、
`nix-fast-build`を直接実行せずに、
リポジトリルートの`./check.sh`を実行してください。

```console
./check.sh
```

既定で処理するのは、
ホストとhome-managerの構成を評価するだけに留めた軽いものです。
手元でCIと同じものを確かめたい時だけ、
構成のビルドとホストのブートテストまで含めて実行してください。

```console
./check.sh --ci-jobs
```

`--push-public`を足すと、
ビルドしたものと既に手元のストアにあるものをniks3-publicへ登録します。
niks3-publicに無いキャッシュ済みの出力は、
substituterから取得してから登録します。
手元では簡単にビルドできるものを、
CIやサーバのために載せておく時に使います。

```console
./check.sh --ci-jobs --push-public
```

処理の本体は`pkgs/dotfiles-check`です。
チェックの振る舞いを変える時は`check.sh`ではなく`pkgs/dotfiles-check`を編集してください。
`nix-fast-build`へ追加の引数を渡す時は、
`./check.sh -- --no-nom`のように`--`の後ろに書きます。

直接実行してはいけない理由は`check.sh`のコメントに、
引数の意味は`pkgs/dotfiles-check`の各モジュールのコメントに書いています。

## 設定の適用は`./install.sh`を使う

設定をシステムに適用する時は、
`nixos-rebuild`や`home-manager`を直接実行せずに、
リポジトリルートの`./install.sh`を実行してください。

```console
./install.sh
```

処理の本体は`pkgs/dotfiles-install`です。
実行環境を判別して適切な適用コマンドを呼び分けて、
NixOSではブートエントリのラベルに使う最新コミットの情報を`last-commit.json`として一時的にstagingします。
適用の振る舞いを変える時は`install.sh`ではなく`pkgs/dotfiles-install`を編集してください。

実行にあたって知っておくべきこと:

- NixOSではsudoを使いますがユーザ側によって解決されるので気にしなくても良いです
- 実行中は`last-commit.json`のstagingにより一時的にgitがdirty状態に見えますが、
  正常に終わった時も、失敗した時やCtrl-Cで止めた時も、終了時に自動でクリーンアップされます
- SIGTERMやSIGHUPで止められた時はクリーンアップされず、`last-commit.json`がstagingされたまま残ります。
  その時は`git reset -- last-commit.json`で外してからファイルを消してください

# リポジトリ構成

ディレクトリごとの構成と決まりは、
それぞれのディレクトリの`README.md`に書いています。

- `home/README.md`: home-managerの設定
- `nixos/README.md`: NixOSのシステム設定
- `nixos/host/seminar/README.md`: 自宅サーバのseminarの概要
- `nixos/host/ynspise/README.md`: seminarの上のコンテナとして動く、Muse向けの作業環境のynspiseの概要
- `pkgs/README.md`: 自作のパッケージ。置くだけで拾われる仕組みと、その制約
- `plugins/README.md`: 個人的な情報のClaudeプラグイン。このリポジトリをmarketplaceとして公開している
- `test/README.md`: Nixのテストの書き方と置き場所

ここやREADMEへ書き足す前に、
実装の近くにコメントとして書けないかを考えてください。

## LLM向けのシンボリックリンク

様々なコーディングエージェント向けの`AGENTS.md`と、
Claude Code向けの`CLAUDE.md`は、
`.github/copilot-instructions.md`へのシンボリックリンクです。
編集するのは`.github/copilot-instructions.md`です。

## Claude Codeの設定

全ホストに共通の設定は`home/core/claude-code.nix`で宣言していて、
`~/.claude/settings.json`として展開されます。
`~/.claude/settings.json`を直接書き換えないでください。
`.claude/settings.json`はこのリポジトリに固有の設定です。

# コメント

コメントは説明しているコードの直前に書きます。
ファイルの冒頭には、
ファイル全体の役割のような、
ファイル全体に関わることだけを書きます。
離れた場所の説明は、
どのコードの話なのかを追いにくいからです。

コードを見れば分かることは書かずに、
なぜそうしているかのような、
コードから読み取れないことを書きます。

過去の経緯は書かずに、
今の状態とその理由を書きます。
上流の不具合を避けているような、
経緯が今の理由そのものである時は、
今も成り立つ理由として書きます。

同じ説明はリポジトリの中で繰り返さずに、
最も根本的な場所に1つだけ書きます。
仕組みの説明はそれを定義している場所に、
ディレクトリの決まりはそのディレクトリの`README.md`に、
リポジトリ全体の決まりはここか`docs/`に書きます。
他の場所から参照するのは、
参照が無いと読み手が誤解しそうな所だけにします。

コメントの中ではMarkdownのテーブルを使わずに、
リストか文章で書きます。
コメントはレンダリングされずにそのまま読まれるからです。

# インフラ構築

マシンの設定を超えるTerraformを使うような外部のインフラの設定は、
[infra.ncaq.net](https://github.com/ncaq/infra.ncaq.net)
リポジトリの方で管理しています。

# シークレット管理

シークレットはsops-nixで管理されています。
gpg鍵で暗号化されたyamlファイルが`secrets/`ディレクトリに格納されています。

設定ファイルは`.sops.yaml`です。

# ネットワーク

このリポジトリで管理している全てのホストはTailscaleに接続されておりtailnet内で通信が可能です。

そのtailnetに参加している全てのデバイスは、
自分の所有しているデバイスであり、
信頼できるものです。

# コンテナとmicroVMのログ

[NixOS Containers](https://wiki.nixos.org/wiki/NixOS_Containers)や、
[microvm.nix](https://github.com/microvm-nix/microvm.nix)のmicroVMの中のサービスのログは、
ホストで`machine-log`を使って読みます。

```console
machine-log
machine-log forgejo --since=-1h
machine-log mcp-nixos -f
```

引数を付けないとマシンの一覧を出します。
マシン名より後ろの引数は`journalctl`へそのまま渡ります。
中のjournalのフィールドが残っているので、
`machine-log forgejo _SYSTEMD_UNIT=forgejo.service`のように絞り込めます。

仕組みは`nixos/isolate/machine-log.nix`に書いています。
