#!/usr/bin/env bash
set -euo pipefail

# 統合チェックの処理の本体は`pkgs/dotfiles-check`です。
# ここはそれをこのリポジトリのflakeからビルドして起動するだけの入口です。
#
# `nix-fast-build`を直接実行してはいけないのは、
# 既定のままだと全システムを評価して失敗し、
# 評価のワーカ数もメモリに合わず、評価の途中でOOMで殺されることがあるためです。
# 詳しい理由は`pkgs/dotfiles-check`の各モジュールのコメントに書いています。

cd "$(dirname "$0")"

exec nix run '.#dotfiles-check' -- "$@"
