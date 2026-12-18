# MuseのVMからtailnetのマシンへ届くためのHTTP CONNECTヘルパ。
#
# VMの外への直接のTCP接続はプロキシに阻まれるので、
# sshの`ProxyCommand`として使い、
# ランタイムのtailnet用プロキシ(`HTTPS_PROXY`のポートを3130に替えたもの)へ
# CONNECTしてトンネルを開きます。
# プロキシの認証情報は環境変数`HTTPS_PROXY`から読み、表示しません。
{ writers }:
writers.writePython3Bin "muse-tunnel-connect" { } (builtins.readFile ./main.py)
