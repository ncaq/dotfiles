#!/usr/bin/env bash
set -euo pipefail

# どこから呼ばれてもこのリポジトリのflakeを見ます。
cd "$(dirname "$0")"

# 今のマシンのシステムの分だけを評価します。
# `nix-fast-build`は既定では`.#checks`の全システムを評価しますが、
# `callCabal2nix`のようなIFDは評価するだけで対象のシステムのderivationをビルドするので、
# そのシステムを実行できないマシンでは評価が失敗します。
# ビルドされるのは元から今のシステムの分だけなので、評価も同じ範囲に揃えます。
# flakeの評価は純粋で今のシステムを知れないので、ここで調べて属性を指定します。
system=$(nix eval --raw --impure --expr builtins.currentSystem)

# 評価してビルドするflakeの出力。
# 既定の`checks`は、ホストの構成を評価するだけに留めた手元向けの軽いものです。
# CIは`CHECK_OUTPUT=ciJobs`を渡して、
# ホストの構成のビルドとブートテストまで含めたものを1回で処理します。
output=${CHECK_OUTPUT:-checks}

# 評価に使うメモリの予算(MiB)。
# 搭載メモリの半分です。
# 残りは、評価の途中から動き出すビルドやブートテストのVMのために空けておきます。
mem_total_kib=0
while read -r key value _; do
  if [ "$key" = MemTotal: ]; then
    mem_total_kib=$value
  fi
done </proc/meminfo
budget_mib=$((mem_total_kib / 2 / 1024))

# 評価のワーカ数。
# `nix-fast-build`の既定はCPUスレッド数ですが、
# このリポジトリはホストの構成の評価が1つで数GiBを使うので、メモリに合わせて抑えます。
# `nix-eval-jobs`のワーカは評価中にGCをしないため、確保した分がそのまま使用量になります。
#
# 予算の3400MiBごとにワーカを1つにします。
# `nix-eval-jobs`は予算に空きがある間しか次の属性を割り振らないので、
# 予算に対してワーカを増やしても速くなりません。
# CPUをランナのVMと同じ11スレッドに絞ったbulletで、予算を約16GiBにして`ciJobs`を評価すると、
# ワーカが4つ、6つ、8つ、11のどれでも33秒から38秒で、増やしても速くなりませんでした。
# ピークは、ワーカが4つの時の13.0GiBから、11の時の15.6GiBへ上がりました。
# 3400MiBを決めた時の計測は https://github.com/ncaq/dotfiles/issues/1752 にあります。
workers=$((budget_mib / 3400))
cpu_threads=$(nproc)
if [ "$workers" -gt "$cpu_threads" ]; then
  workers=$cpu_threads
fi
if [ "$workers" -lt 1 ]; then
  workers=1
fi

# ワーカ1つあたりのメモリの取り分(MiB)。
# ワーカ数との積が予算になるように決めます。
max_memory_mib=$((budget_mib / workers))

# `--eval-workers`は、上で求めた評価のワーカ数です。
# `--eval-max-memory-size`は、上で求めたワーカ1つあたりの取り分です。
# `nix-eval-jobs`は2.35.3から、ワーカ数とこの値の積を全ワーカの合計の予算として扱います。
# 予算に空きがある間だけ次の属性を割り振り、
# 属性を1つ評価し終えたワーカが取り分を超えていたら、ワーカを作り直します。
# それでも合計が予算を超えたら、一番大きいワーカを止めて、その属性を単独で評価し直します。
# 単独でも予算に収まらない属性は評価エラーになるので、
# 予算には一番重いホストの構成を単独で評価できる大きさが要ります。
# 実測では、予算が約4GiBだと`boot-test-seminar`などが評価エラーになり、
# 約8GiBだと通りますが、評価し直しが起きて時間が倍になりました。
# `--option eval-cache false`は、
# 評価のワーカが評価キャッシュを取り合って出す競合の警告を抑止するものです。
# 警告が大量に出て結果が読みにくくなるのを防ぐだけで、チェックの結果は変わりません。
# `--skip-cached`は、
# ビルドキャッシュがあるものはスキップして高速化するものです。
arguments=(
  --flake ".#$output.$system"
  --eval-workers "$workers"
  --eval-max-memory-size "$max_memory_mib"
  --option eval-cache false
  --skip-cached
)

# `--no-nom`は、
# 端末を書き換える進捗表示をやめて、ログとして読める出力にするものです。
# CIやコーディングエージェントのように出力が端末ではない時だけ付けます。
if [ ! -t 1 ]; then
  arguments+=(--no-nom)
fi

# このスクリプトへの追加の引数は、そのまま`nix-fast-build`へ渡します。
arguments+=("$@")

# `nix-fast-build`は、このリポジトリのラッパを使います。
# home-managerの環境やセルフホステッドランナのVMのようにPATHにあれば、
# flakeの評価を省けるのでそれを使います。
# PATHに無い環境では、flakeが出している同じラッパを使います。
if command -v nix-fast-build >/dev/null 2>&1; then
  exec nix-fast-build "${arguments[@]}"
else
  exec nix run '.#nix-fast-build' -- "${arguments[@]}"
fi
