# seminar

自宅サーバです。
ローカルネットワークとtailnetへ様々なサービスを公開していて、
一部はCloudflare Tunnelでインターネットにも公開しています。

サービスのうち隔離が容易で隔離する意味のあるものは、
[NixOS Containers](https://wiki.nixos.org/wiki/NixOS_Containers)か、
[microvm.nix](https://github.com/microvm-nix/microvm.nix)で隔離しています。

Muse向けの作業環境のynspiseも、コンテナとしてここで動かしています。
ynspiseは独立したホストで、概要は`nixos/host/ynspise/README.md`に書いています。

大容量のデータは`/mnt/noa`のbtrfs RAID1C3に置いています。

PostgreSQLはコンテナで動かしています。
クライアントはそれぞれ専用のUnixソケット(`/run/postgresql-client/<name>`)へ、
コンテナの中の中継を通してpeer認証で接続します。
