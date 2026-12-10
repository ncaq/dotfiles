# NixOS以外のLinuxへのインストール

NixOS以外のLinuxへ、
home-managerでこのdotfilesの設定をインストールする手順です。
Nixがまだ無ければ`install.sh`が入れます。

## 対象

- x86_64かaarch64のLinux
- systemdで起動している環境を想定しています

ユーザ名については[README](../../README.md)の注意を参照してください。

## 前提

- `git`があること。cloneに使います
- Nixがまだ無い場合は以下も要ります
  - `curl`があること
  - rootか、`sudo`でrootになれるユーザであること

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
flakesが有効になっていなくても、
`install.sh`の実行の間だけ有効にします。

### home-managerの構成を適用する

アーキテクチャを判別して、
対応するhome-managerの構成を`home-manager switch`で適用します。
`home-manager`コマンドがまだ入っていなくても動きます。
この適用にはroot権限は要りません。

## systemdが無い環境

systemdで起動していない環境では、
Nixのデーモンを使わない構成で入れます。
この構成ではrootとrootになれるユーザしかNixを使えないので、
一般ユーザで実行するとNixのインストールの後の適用で失敗します。
コンテナのようにrootで動かす環境のための、手当て程度の対応です。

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
