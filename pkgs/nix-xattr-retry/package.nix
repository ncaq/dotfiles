# 拡張属性を後から付けられるファイルシステムの上でもストアへパスを追加できるようにしたNix。
#
# MuseのVMではランタイムが、ホーム配下などに作られたファイルへ
# `user.hatch_tainted`などの拡張属性を非同期に付けます。
# Nixはストアパスを正規化する時に拡張属性の一覧を取得しますが、
# 一覧の大きさを問い合わせてから実際に読むまでの間に属性が増えると、
# 2回目の`llistxattr`が`ERANGE`で失敗してパスの追加ごと落ちます。
# 調査の経緯は https://github.com/ncaq/dotfiles/issues/2030 に書いています。
#
# パッチは`ERANGE`の時だけ大きさを問い合わせ直して読み直し、
# 一覧に載っていた属性が削除の前に消えていても失敗にしません。
# 付けられる属性そのものは`ignored-acls`に列挙して残す前提です。
#
# 上流のNixにも提案できる修正なので、取り込まれたらこのパッケージは消します。
# パッチは`nixVersions.stable`の版に合わせているので、
# 版が上がって当たらなくなったらビルドが失敗して気付けます。
{ nixVersions }:
nixVersions.stable.appendPatches [ ./listxattr-retry-on-erange.patch ]
