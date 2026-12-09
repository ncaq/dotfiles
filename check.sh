#!/usr/bin/env bash
set -euo pipefail

# 統合チェックの処理の本体は`pkgs/dotfiles-check`です。
# ここはそれをこのリポジトリのflakeからビルドして起動するだけの入口です。
#
# 既定では、ホストの構成を評価するだけに留めた手元向けの軽い`checks`を処理します。
# `--ci-jobs`を渡すと、CIと同じく、ホストの構成のビルドとブートテストまで含めた`ciJobs`を処理します。
# `--nix-on-droid-jobs`のような他の出力の引数と並べると、それぞれを順に処理します。
# `--`より後ろの引数は、そのまま`nix-fast-build`へ渡ります。
#
# `nix-fast-build`を直接実行してはいけないのは、
# 既定のままだと全システムを評価して失敗し、
# 評価のワーカ数もメモリに合わず、評価の途中でOOMで殺されることがあるためです。
# 詳しい理由は`pkgs/dotfiles-check`の各モジュールのコメントに書いています。

# どこから呼ばれてもこのリポジトリのflakeを見ます。
cd "$(dirname "$0")"

exec nix run '.#dotfiles-check' -- "$@"
