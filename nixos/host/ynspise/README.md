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
  アドレス、出口の制限、リソースの上限、残すディレクトリを持ちます
- 中のシステムはこのディレクトリの構成で、
  seminarの`/nix/var/nix/profiles/per-container/ynspise`のプロファイルから起動します
- プロファイルが無い初回だけ、seminarが自分の構成と一緒にビルドしたものを置きます。
  以後はseminarへ設定を適用しても、中のシステムは変わりません

## 設定の適用

他のホストと同じく、ynspiseの中でリポジトリルートの`./install.sh`を実行します。
プロファイルはseminarの側にあるので、世代はコンテナを再起動しても残ります。

seminarからの`nixos-container update ynspise`は使いません。
nixpkgsの`nixos-container`は、
設定ファイルから読んだflakeの属性名を`container`に決め打ちするので、ynspiseの構成を引けません。

## 残るもの

コンテナのルートは起動のたびに作り直します。
残るのは`persist.nix`に並べたディレクトリだけです。

## Nix

ストアはseminarのものを読み取り専用で共有していて、
ビルドも取得もseminarのnix-daemonが行います。
中のユーザはseminarのnix-daemonからは信頼されないクライアントで、
GitHub Actionsのランナのコンテナ(`nixos/host/seminar/github-runner/github-runner-x64.nix`)と同じ扱いです。
ビルドはseminarのnix-daemonの側で動くので、コンテナのCPUとメモリの上限には入りません。

## 初回の手作業

tailnetへの参加だけは宣言できません。
初回にseminarから中へ入って認証します。

```console
sudo nixos-container root-login ynspise
tailscale up
```

状態は残すディレクトリに入るので、コンテナを再起動しても参加したままです。
