-- | 評価に使うメモリとワーカ数の割り振り。
module DotfilesCheck.Plan
  ( Plan (..)
  , planEvaluation
  ) where

import Himari

data Plan = Plan
  { workers :: Natural
  -- ^ 評価のワーカ数。
  , maxMemoryMib :: Natural
  -- ^ ワーカ1つあたりのメモリの取り分(MiB)。ワーカ数との積が予算になる。
  }
  deriving stock (Eq, Show)

-- | 使えるメモリ(KiB)とCPUスレッド数から、評価の割り振りを決める。
--
-- 評価に使うメモリの予算は、使えるメモリの半分にする。
-- 手元とGitHubホステッドのランナでは、
-- 残りを、評価の途中から動き出すビルドやブートテストのVMのために空けておく。
-- セルフホステッドランナでは、ビルドもブートテストのVMもホストのnix-daemonの側で上限の外で動く。
-- 残りは、予算を越えて膨らむ評価と、ランナやキャッシュへの登録のプロセスのための余裕になる。
-- `nix-eval-jobs`の予算は次の属性を割り振るかの目安で、使用量を止める上限ではない。
--
-- `nix-fast-build`の既定のワーカ数はCPUスレッド数だが、
-- このリポジトリはホストの構成の評価が1つで数GiBを使うので、メモリに合わせて抑える。
-- `nix-eval-jobs`のワーカは評価中にGCをしないため、確保した分がそのまま使用量になる。
--
-- 予算の3400MiBごとにワーカを1つにする。
-- `nix-eval-jobs`は予算に空きがある間しか次の属性を割り振らないので、
-- 予算に対してワーカを増やしても速くならない。
-- CPUをランナと同じ11スレッドに絞ったbulletで、予算を約16GiBにして`ciJobs`を評価すると、
-- ワーカが4つ、6つ、8つ、11のどれでも33秒から38秒で、増やしても速くならなかった。
-- ピークは、ワーカが4つの時の13.0GiBから、11の時の15.6GiBへ上がった。
-- 3400MiBを決めた時の計測は https://github.com/ncaq/dotfiles/issues/1752 にある。
--
-- ワーカ数はCPUスレッド数を超えないようにして、メモリが少なくても1つは動かす。
planEvaluation :: Natural -> Natural -> Plan
planEvaluation memoryLimitKib cpuThreads =
  Plan{workers, maxMemoryMib = budgetMib `div` workers}
 where
  budgetMib = memoryLimitKib `div` 2 `div` 1024
  workers = max 1 (min cpuThreads (budgetMib `div` 3400))
