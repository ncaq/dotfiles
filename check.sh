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
# aarch64-linuxのランナでは`CHECK_OUTPUT=nixOnDroidJobs`を渡して、
# Nix-on-Droidの実機で使うものをビルドします。
output=${CHECK_OUTPUT:-checks}

# このプロセスが使えるメモリ(KiB)。
# 搭載メモリと、自分のcgroupから上へ辿って見つかるメモリの上限のうち、一番小さいものです。
#
# cgroupの上限が効くのはセルフホステッドランナです。
# `/proc/meminfo`にはホストの搭載メモリがそのまま見えるので、
# ランナのサービスに掛かっている上限(`nixos/host/seminar/github-runner/github-runner-x64.nix`)を読まないと、
# 上限より大きな予算でワーカを動かして、評価の途中でOOMで殺されます。
# 手元とGitHubホステッドのランナには上限が無く、搭載メモリがそのまま使えるメモリになります。
mem_limit_kib=0
while read -r key value _; do
  if [ "$key" = MemTotal: ]; then
    mem_limit_kib=$value
  fi
done </proc/meminfo
cgroup=
while IFS=: read -r hierarchy _ path; do
  # cgroup v2の行は階層のIDが0です。
  if [ "$hierarchy" = 0 ]; then
    cgroup=$path
  fi
done </proc/self/cgroup
cgroup_dir=/sys/fs/cgroup$cgroup
while true; do
  if [ -r "$cgroup_dir/memory.max" ]; then
    read -r memory_max <"$cgroup_dir/memory.max"
    # 上限が無い時は`max`と書かれています。
    if [ "$memory_max" != max ] && [ "$((memory_max / 1024))" -lt "$mem_limit_kib" ]; then
      mem_limit_kib=$((memory_max / 1024))
    fi
  fi
  case "$cgroup_dir" in
  /sys/fs/cgroup/*) cgroup_dir=${cgroup_dir%/*} ;;
  *) break ;;
  esac
done

# 評価に使うメモリの予算(MiB)。
# 使えるメモリの半分です。
# 手元とGitHubホステッドのランナでは、
# 残りを、評価の途中から動き出すビルドやブートテストのVMのために空けておきます。
# セルフホステッドランナでは、ビルドもブートテストのVMもホストのnix-daemonの側で上限の外で動きます。
# 残りは、予算を越えて膨らむ評価と、ランナやキャッシュへの登録のプロセスのための余裕になります。
# `nix-eval-jobs`の予算は次の属性を割り振るかの目安で、使用量を止める上限ではありません。
budget_mib=$((mem_limit_kib / 2 / 1024))

# 評価のワーカ数。
# `nix-fast-build`の既定はCPUスレッド数ですが、
# このリポジトリはホストの構成の評価が1つで数GiBを使うので、メモリに合わせて抑えます。
# `nix-eval-jobs`のワーカは評価中にGCをしないため、確保した分がそのまま使用量になります。
#
# 予算の3400MiBごとにワーカを1つにします。
# `nix-eval-jobs`は予算に空きがある間しか次の属性を割り振らないので、
# 予算に対してワーカを増やしても速くなりません。
# CPUをランナと同じ11スレッドに絞ったbulletで、予算を約16GiBにして`ciJobs`を評価すると、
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
# `--skip-cached`は、
# ローカルのストアかバイナリキャッシュに出力が既にあるものを、
# ビルドもダウンロードもせずに飛ばします。
arguments=(
  --flake ".#$output.$system"
  --eval-workers "$workers"
  --eval-max-memory-size "$max_memory_mib"
  --skip-cached
)

# キャッシュへの登録。
# nix-daemonがランナのユーザを信頼している時は、
# `ncaq/nix-composite-action`が設定する`post-build-hook`がビルドのたびに登録するので、ここでは何もしません。
# セルフホステッドランナはホストのnix-daemonから信頼されていないので、`post-build-hook`を使えません。
# その時はアクションが、明示的に登録するための宛先とトークンのファイルを、
# `niks3`が読む環境変数で渡してきます。
# 渡された時だけ、`nix-fast-build`にビルドしたものを登録させます。
# `--niks3-server`は属性の出力を、
# `--push-build-closure`は途中でビルドしたderivationの出力も、ビルドが終わるたびに登録します。
# `post-build-hook`が登録するのと同じ範囲です。
# `post-build-hook`と違って、登録に失敗すると`nix-fast-build`も失敗します。
if [ -n "${NIKS3_SERVER_URL:-}" ] && [ -n "${NIKS3_AUTH_TOKEN_FILE:-}" ]; then
  arguments+=(--niks3-server "$NIKS3_SERVER_URL" --push-build-closure)
fi

# このスクリプトへの追加の引数は、そのまま`nix-fast-build`へ渡します。
arguments+=("$@")

# `nix-fast-build`は、flake.lockで固定したものを使います。
exec nix run '.#nix-fast-build' -- "${arguments[@]}"
