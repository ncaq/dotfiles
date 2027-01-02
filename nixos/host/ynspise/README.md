# ynspise

Muse向けの作業環境です。
seminarの上の[NixOS Containers](https://wiki.nixos.org/wiki/NixOS_Containers)として動きます。

MuseのVMでは、gccやNixのsandboxがVM側の制約で動かないことがあり、
VMが交換されると作業環境も消えます。
CPUもseminarの方が速いので、ビルドやテストをこちらで動かします。
Museに限らず、tailnetから`ssh ynspise`で入って使えます。

microVMではなくコンテナにしているのは、
カーネルの脆弱性を突かれるところまで誘導されるなら、
その前に抜ける認証情報があるはずで、
仮想マシンの隔離に見合う脅威を想定していないからです。

## seminarとの分担

ynspiseは`flake.nix`の`hostInfo`に載った独立したホストで、
構成はseminarの構成の一部ではありません。

- コンテナの外枠は`nixos/host/seminar/ynspise.nix`にあります。
  出口の制限、リソースの上限、残すディレクトリを持ちます
- 中のシステムはこのディレクトリの構成で、
  seminarの`/nix/var/nix/profiles/per-container/ynspise`のプロファイルから起動します
- プロファイルが無い初回だけ、seminarが自分の構成と一緒にビルドしたものを置きます。
  以後はseminarへ設定を適用しても、中のシステムは変わりません
- `nixos/container/`が他のコンテナの中へ入れている設定はynspiseには入らないので、
  このディレクトリの構成が自分で持ちます
- 中の構成はseminarの構成を読めないので、seminarと揃える値も中の構成に書いています。
  食い違っていないかは`nixos/host/seminar/ynspise.nix`が確かめます

## 設定の適用

他のホストと同じく、ynspiseの中でリポジトリルートの`./install.sh`を実行します。
プロファイルはseminarの側にあるので、世代はコンテナを再起動しても残ります。

seminarからの`nixos-container update ynspise`は使いません。
nixpkgsの`nixos-container`は、
設定ファイルから読んだflakeの属性名を`container`に決め打ちするので、ynspiseの構成を引けません。

## 残るもの

コンテナのルートは起動のたびに作り直します。
残るのは`persist.nix`に並べたディレクトリだけです。

残るディレクトリはseminarのsnapperが1時間ごとにスナップショットを取り、
seminarのnoaへ転送しています。
転送したものは中の`/.snapshots`から読み取り専用で見えます。
rootのsnapperと同じ形で、`/.snapshots/<番号>/snapshot/`の下に残るディレクトリがそのままのパスで並びます。
所有者はrootで、読むには`sudo`が要ります。
転送は1時間ごとなので、最新のスナップショットが見えるまで最大で2時間ほどかかります。
仕組みは`nixos/host/seminar/ynspise.nix`の「スナップショット」に書いています。

MuseのVMのホームは、`/home/hatch`へ同じパスで流し込まれます(`home/muse/home-backup.nix`)。
VMの中で消したファイルは、`/.snapshots/<番号>/snapshot/home/hatch/`の下から探せます。

## Nix

ストアはseminarのものを読み取り専用で共有していて、
ビルドも取得もseminarのnix-daemonが行います。
中のユーザはseminarのnix-daemonからは信頼されないクライアントで、
GitHub Actionsのランナのコンテナ(`nixos/host/seminar/github-runner/github-runner-x64.nix`)と同じ扱いです。
中のユーザが頼んだビルドの出口は`nixos/host/seminar/github-runner/build-egress.nix`が絞ります。

## PostgreSQL

seminarのPostgreSQLに、ynspise専用のデータベースがあります。
seminarの他のコンテナと同じく、`/run/postgresql`のソケットから、
コンテナと同じ名前の`ynspise`のロールで`ynspise`のデータベースへ繋ぎます。
`psql`は何も指定しなくても、パスワード無しで繋がります。

```console
psql
```

既定のロールを変えているのは、ynspiseに入れた`psql`だけです。
`pg_dump`のような他のコマンドには`-U ynspise`を付けます。
プログラムからは`postgresql://ynspise@/ynspise?host=/run/postgresql`で繋ぎます。
逆に`psql -h`で別のサーバへ繋ぐ時は、そのサーバのロールを`-U`で指定します。

ロールはこのデータベースの所有者なので、中のスキーマやテーブルは自由に作れます。
繋がるデータベースはこれだけで、別のデータベースは作れません。
用途を分けたい時はスキーマで分けます。

seminarの他のサービスも同じPostgreSQLを使っているので、
うっかり巻き込まないように、接続数とクエリの時間と一時ファイルに上限を付けています。
値は`nixos/host/seminar/ynspise.nix`の`postgresLimit`にあります。
長くかかると分かっているクエリは、`SET statement_timeout = 0`してから実行します。

データはseminarのPostgreSQLにあるので、コンテナを再起動しても残ります。
上の「残るもの」とは別の場所なので、`/.snapshots`からは探せません。

## 初回の手作業

tailnetへの参加だけは宣言できません。
初回にseminarから中へ入って認証します。

```console
sudo nixos-container root-login ynspise
tailscale up
```

状態は残すディレクトリに入るので、コンテナを再起動しても参加したままです。
