/**
  Nixのビルドのプロセスの出口を、インターネットだけに絞る。

  ランナのジョブはホストのnix-daemonにビルドさせる(`github-runner-x64.nix`)。
  fixed-output derivationのbuilderは、取得のためにホストのネットワーク名前空間で動く。
  信頼されないクライアントでも任意のbuilderを持つfixed-output derivationを送れるので、
  何も絞らないと、ジョブはbuilderを通して自宅LANにもtailnetにも他のコンテナにも、
  ホストのloopbackで待ち受けるサービスにも届く。
  出力のハッシュが合わなくてもビルドログはクライアントへ流れるので、応答も読める。
  ランナのコンテナからの転送は`local.machineEgress`が絞っているが、
  この経路はホスト自身が出すパケットで、forwardのフックを通らない。

  ビルドはnix-daemonが動的に割り当てたUIDで動くので、
  そのUIDが出すパケットをoutputのフックで絞る。
  絞り方は`local.internetOnlyOutputRules`(`nixos/isolate/machine-egress.nix`)で、
  何を落とすかと理由もそちらに書いている。
  fixed-output derivationのサンドボックスにはホストの`/etc/resolv.conf`が写されていて、
  builderの名前解決はそこで通すsystemd-resolvedのスタブへの問い合わせになる。

  # 効く範囲

  どのクライアントが頼んだビルドかは見分けられないので、このホストの全てのビルドに効く。
  影響を受けるのは、ネットワークを使うfixed-output derivationだけ。

  - 普通のビルドとNixOS Testは専用のネットワーク名前空間で動くので、ここのルールを通らない
  - substituterからの取得はnix-daemon自身がrootで行うので、絞られない。
    tailnet経由のniks3-privateからの取得もそのまま動く
  - LANやtailnetの中から取得するfixed-output derivationは、このホストではビルドできなくなる

  # 止められないもの

  抽象名前空間のUNIXドメインソケットは、
  ホストのネットワーク名前空間で動くbuilderからはサンドボックスに関係なく見えて、
  ここのルールでは接続を止められない(`nixos/isolate/machine-egress.nix`)。
  今のseminarには、抽象名前空間で接続を待ち受けるサービスが無いことを前提にしている。
  あるのは、systemd-udevdが自動で名前を付けたデータグラムのソケットだけ。
  そのようなサービスを足す時は、`ss -xl`の`@`で始まる行で確かめる。

  ランナを動かすホストだけの都合なので、seminarのランナの設定と並べて置いている。
*/
{ lib, config, ... }:
let
  # nix-daemonがビルドへ割り当てるUIDの範囲。
  # `auto-allocate-uids`が使う`start-id`と`id-count`の、Nixの既定値。
  # 設定で変えていないことをassertionで、
  # Nixの既定値が変わっていないことを`build-egress.test.nix`で確かめる。
  startId = 872415232;
  idCount = 8388608;
in
{
  options.local.nixBuildUids = lib.mkOption {
    type = lib.types.attrsOf lib.types.ints.positive;
    readOnly = true;
    default = {
      first = startId;
      last = startId + idCount - 1;
    };
    description = ''
      出口を絞っている、Nixのビルドのプロセスの最初と最後のUID。
      `build-egress.test.nix`がNixの既定値と比べるために読む。
    '';
  };

  config = {
    networking.nftables.tables.nix-build-egress = {
      family = "inet";
      content = ''
        ${config.local.privateNetworkSets}
        chain output {
          type filter hook output priority filter; policy accept;
          meta skuid ${toString config.local.nixBuildUids.first}-${toString config.local.nixBuildUids.last} jump build
        }

        chain build {
          ${config.local.internetOnlyOutputRules}
        }
      '';
    };

    assertions = [
      {
        assertion = config.nix.settings.auto-allocate-uids or false;
        message = "nix-build-egress: ビルドのUIDの範囲で絞っているので、`auto-allocate-uids`が要ります";
      }
      {
        assertion = !(config.nix.settings ? start-id) && !(config.nix.settings ? id-count);
        message = "nix-build-egress: `start-id`と`id-count`を変える時は、絞るUIDの範囲も合わせる必要があります";
      }
      {
        assertion = config.services.resolved.enable;
        message = "nix-build-egress: ビルドの名前解決をsystemd-resolvedのスタブ宛だけ通しているので、systemd-resolvedが要ります";
      }
    ];
  };
}
