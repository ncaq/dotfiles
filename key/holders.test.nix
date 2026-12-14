# `holders.nix`の末尾の`assert`と`holders.json`の書き間違いの検査を、CIで必ず走らせる。
# `holders.nix`はまだどのモジュールからも読み込まれていないので、
# ホストの評価だけでは走らない。
# 使うモジュールができたら、このファイルは消してよい。
_: (import ./holders.nix) ? capabilitiesOf
