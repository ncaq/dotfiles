# PostgreSQLのコンテナの中継のソケットへ、ホストのクライアントが繋がることを確認します。
#
# コンテナの中のクライアントのユーザが作ったソケットが、
# `pick`のユーザ名前空間とidmapを越えてホストから同じユーザの所有に見えないと、繋がりません。
# `postgresql-ready.service`は、ホストのユーザとして自分専用のソケットへ繋がった時だけ起動し終えます。
# 他のクライアントのソケットも、同じ定義から同じ渡し方で作られます。
#
# 中継の先の認証とデータベースと拡張は、`nixos/host/seminar/postgresql.test.nix`が見ています。
{ config, ... }: if config.containers ? postgresql then { } else null
