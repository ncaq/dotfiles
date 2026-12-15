#!/usr/bin/env bash
# `muse.sh`の`bootstrap_muse_nix`がbubblewrapの中で走らせる処理です。
# ここでは`/nix`はtmpfsの上の公式のNixのストアです。
# 公式のNixでパッチを当てたNixを取ってきて、
# パッチを当てたNixでホームディレクトリ配下のストアへコピーします。
#
# 引数は以下の順です。
#
# - 公式のNixのtarballを展開したディレクトリ
# - ホームディレクトリ配下のストアの親。ストアの実体は`<この値>/nix/store`
# - 取ってきたNixを置くGCのルートのパス
set -euo pipefail

tarball_dir=$1
store_parent=$2
bootstrap_nix=$3

# tarballのストアには、Nixのコンポーネントのライブラリなども入っています。
# 実行ファイルの`nix`を持つ`nix-<版>`だけを選びます。
official_nix=
for candidate in /nix/store/*-nix-[0-9]*; do
  if [[ -x $candidate/bin/nix ]]; then
    official_nix=$candidate
    break
  fi
done
if [[ -z $official_nix ]]; then
  echo "公式のNixのtarballに nix の実行ファイルが見つかりません" >&2
  exit 1
fi

# tarballのストアのパスをデータベースへ登録します。
# 前の実行が途中で失敗して作業ディレクトリが残っていれば、登録は済んでいます。
# データベースは登録の途中でも作られるので、登録を終えた時に置く印で見分けます。
loaded=/nix/var/nix/dotfiles-bootstrap-db-loaded
if [[ ! -e $loaded ]]; then
  "$official_nix/bin/nix-store" --load-db <"$tarball_dir/.reginfo"
  touch "$loaded"
fi

# パッチを当てたNixは普段はCIがビルドしてキャッシュへ載せたものを取ってきます。
# 載る前に実行してもここでビルドできるように、ビルドは禁止しません。
# マニュアルの出力は要らないので、実行ファイルのある出力だけを取ります。
patched_nix=$("$official_nix/bin/nix" build --no-link --print-out-paths \
  --accept-flake-config '.#nix-xattr-retry^out')

# ここから先はパッチを当てたNixで、ホームディレクトリ配下のストアへ書きます。
# 論理的なストアの場所は`/nix/store`のまま、実体を`<store_parent>/nix/store`に置きます。
# 署名はキャッシュから取ってくる時に確かめているので、コピーでは確かめ直しません。
"$patched_nix/bin/nix" copy --no-check-sigs --to "local?root=$store_parent" "$patched_nix"

# 適用までの間に使うNixをGCで消されないように、GCのルートに置きます。
# 完了の印も兼ねるので、コピーが終わってから置きます。
mkdir -p "$(dirname "$bootstrap_nix")"
ln -sfn "$patched_nix" "$bootstrap_nix"
