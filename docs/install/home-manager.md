# NixOS以外のLinuxへのインストール

NixOS以外のLinuxへ、
home-managerでこのdotfilesの設定をインストールする手順です。
Nixがまだ無ければ`install.sh`が入れます。

## 対象

x86_64かaarch64のLinuxです。
ユーザ名については[README](../../README.md)の注意を参照してください。

## 前提

Nixがまだ無い場合は以下が要ります。

- `curl`があること
- rootか、`sudo`でrootになれるユーザであること

`install.sh`が使う`git`は、
無ければNixで足すので要りません。

## インストールの手順

```zsh
git clone https://github.com/ncaq/dotfiles.git
cd dotfiles
./install.sh
```

## `install.sh`がすること

### Nixが無ければ入れる

`nix`コマンドが見つからなければ、
[NixOS公式のRust製インストーラ](https://github.com/NixOS/nix-installer)で最新のNixを入れます。
インストーラは自分で`sudo`を使ってrootになります。

インストールの時に以下を設定します。

- flakesを有効にします
- dotfilesのパッケージを載せているniks3-publicを、
  バイナリキャッシュとして`/etc/nix/nix.custom.conf`に登録します

既にNixが入っていれば、それをそのまま使います。
Rust製のインストーラや従来のインストーラのマルチユーザで入れたものも、
従来のインストーラのシングルユーザで入れたものも使えます。

### home-managerの構成を適用する

アーキテクチャを判別して、
対応するhome-managerの構成を`home-manager switch`で適用します。
`home-manager`コマンドがまだ入っていなくても動きます。
この適用にはroot権限は要りません。

## systemdが無い環境

systemdで起動していない環境では、
Nixのデーモンを使わない構成で入れます。
この構成ではrootしかNixを使えないので、
`sudo`できる一般ユーザで実行しても、
Nixのインストールの後の適用で失敗します。
rootで実行してください。

## MuseのVM

`/opt/muse`と`/opt/hatch`があるとMuseのVMとみなして、
MuseのVMに入っているNode.jsで`pkgs/dotfiles-install-muse/src/muse.ts`を動かし、
公式のインストーラを使わずにNixを用意して、
Muse向けの構成`homeConfigurations.muse`を適用します。

- 永続するのはホームディレクトリだけなので、
  ストアの実体は`~/nix`に置いて、
  `/nix`をそこへのシンボリックリンクにします
- ホームディレクトリ配下のファイルにはランタイムが拡張属性を付けるので、
  それでもストアへパスを足せるようにパッチを当てたNix(`pkgs/nix-xattr-retry`)を使います
- 最初の1回だけ、
  公式のNixのtarballをtmpfsの`/var/tmp`の上でbubblewrapを使って動かし、
  パッチを当てたNixを取ってきて`~/nix`へ入れます
- エージェントのシェルは初期化ファイルを読まないので、
  プロファイルのコマンドへのリンクを全てPATHの`/usr/local/bin`に張ります。
  `/usr/local/bin`に既にあるファイルは上書きしません。
  `/usr/bin`にもあるコマンドは、
  PATHで前にある`/usr/local/bin`のプロファイルのものが使われます
- VMが置き換わった後は、
  `install.sh`を実行し直せば`/nix`とコマンドのリンクを張り直して元に戻ります。
  実行するたびに構成も適用します

細かい手順と理由は`pkgs/dotfiles-install-muse/src/muse.ts`のコメントと、
<https://github.com/ncaq/dotfiles/issues/2030>に書いています。

### 書き込みが`Operation not permitted`で失敗する時

MuseのVMでは、
Nixの書き込みが`Operation not permitted`で失敗することがあります。
ランタイムが書き込みを制限しているように見えますが、
条件は分かっていません。
大量に書き込んだ後ほど起きやすく、
ひどい時はNixやbubblewrapが起動してすぐに失敗します。

`install.sh`を何回か実行し直してください。

- ブートストラップの作業ディレクトリ`/var/tmp/dotfiles-nix-bootstrap-<版>`は失敗しても残るので、
  再実行すると取ってきたものを使って続きから進みます
- 適用の途中で失敗しても、`~/nix`に取ってきたパスは残るので、
  再実行すると取ってきていないパスから進みます
- 何回か実行し直しても進まない時は、
  時間を置くか、VMが置き換わってから実行し直します

## 更新

```zsh
cd dotfiles
./install.sh
```

## Nixのアンインストール

`install.sh`が入れたNixは、
インストーラが置いていった以下のコマンドで取り除けます。

```zsh
/nix/nix-installer uninstall
```

### MuseのVM

MuseのVMでは公式のインストーラを使わないので、
`/nix/nix-installer`はありません。
`/nix`のシンボリックリンクと、
ストアの実体の`~/nix`を消してください。
ストアのファイルには書き込みの権限が無いので、
先に権限を足してから消します。
ブートストラップが途中で失敗していれば、
作業ディレクトリも残っているので一緒に消します。
作業ディレクトリは無いのが普通なので、
合うものが無いglobで止まるzshでも動くように`find`で探します。

```zsh
rm /nix
chmod -R u+w ~/nix
rm -rf ~/nix
find /var/tmp -maxdepth 1 -name 'dotfiles-nix-bootstrap-*' -exec chmod -R u+w {} + -exec rm -rf {} +
```

home-managerが置いた`~/.nix-profile`などのシンボリックリンクは、
`~/nix`を消すと辿れなくなるので、
要らなければ消してください。
