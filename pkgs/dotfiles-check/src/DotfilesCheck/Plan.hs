-- | 評価に使うメモリとワーカ数の割り振り。
module DotfilesCheck.Plan
  ( Plan (..)
  , Work (..)
  , planEvaluation
  ) where

import Himari

-- | 評価と一緒に何をするか。
data Work
  = -- | 評価したものをビルドする。
    EvaluateAndBuild
  | -- | 評価だけを行う。
    EvaluateOnly
  deriving stock (Eq, Show)

data Plan = Plan
  { workers :: Natural
  -- ^ 評価のワーカ数。
  , maxMemoryMib :: Natural
  -- ^ ワーカ1つあたりのメモリの取り分(MiB)。ワーカ数との積が予算になる。
  }
  deriving stock (Eq, Show)

-- | 一緒にすることと、使えるメモリ(KiB)とCPUスレッド数から、評価の割り振りを決める。
--
-- 評価に使うメモリの予算は、ビルドもする時は使えるメモリの半分にする。
-- 手元とGitHubホステッドのランナでは、
-- 残りを、評価の途中から動き出すビルドやブートテストのVMのために空けておく。
-- セルフホステッドランナでは、ビルドもブートテストのVMもホストのnix-daemonの側で上限の外で動く。
-- 残りは、予算を越えて膨らむ評価と、ランナやキャッシュへの登録のプロセスのための余裕になる。
-- `nix-eval-jobs`の予算は次の属性を割り振るかの目安で、使用量を止める上限ではない。
--
-- 評価だけを行う時は、ビルドのために空けておく分が要らないので、4分の3にする。
--
-- `nix-fast-build`の既定のワーカ数はCPUスレッド数だが、
-- このリポジトリはホストの構成の評価が1つで数GiBを使うので、メモリに合わせて抑える。
-- 一番重いseminarの構成は単独で約5.4GiBを使う。
-- ワーカにGCをさせているので(`package.nix`)、確保した量ではなく生きているデータの量に近い。
--
-- 予算の3400MiBごとにワーカを1つにする。
-- `nix-eval-jobs`は予算に空きがある間しか次の属性を割り振らないので、
-- 予算に対してワーカを増やしても速くならない。
-- CPUをランナと同じ11スレッドに絞ったbulletで、予算を約16GiBにして`ciJobs`を評価すると、
-- ワーカが4つで110秒から115秒、6つで94秒、8つで102秒、11で103秒で、増やしても大きくは速くならなかった。
-- ピークはどれも15.2GiBから16.0GiBで、予算いっぱいまで使う。
-- 3400MiBを決めたのはワーカにGCをさせる前で、その時の計測は https://github.com/ncaq/dotfiles/issues/1752 にある。
--
-- 予算が小さくても、ワーカは3つより減らさない。
-- ワーカは属性を評価し終えるたびに、前の属性の評価結果を抱えたまま次の属性を受け取り、
-- 取り分を超えるまで作り直されない。
-- ワーカを減らすと取り分が予算に近付くので、
-- 太ったワーカが重いホストの構成を受け取って予算を超え、評価の途中で止められてやり直しになる。
-- メモリが16GiBのマシンに当たる約8GiBの予算で`checks`を処理すると、
-- ワーカが2つでは3回止められて89秒で、3つでは1回も止められずに55秒だった。
-- メモリが16GiBに満たないマシンは想定していないので、それより小さい予算に合わせた調整はしていない。
--
-- ワーカ数はCPUスレッド数を超えないようにする。
planEvaluation :: Work -> Natural -> Natural -> Plan
planEvaluation work memoryLimitKib cpuThreads =
  Plan{workers, maxMemoryMib = budgetMib `div` workers}
 where
  budgetMib = budgetKib `div` 1024
  budgetKib = case work of
    EvaluateAndBuild -> memoryLimitKib `div` 2
    EvaluateOnly -> memoryLimitKib * 3 `div` 4
  workers = max 1 (min cpuThreads (max 3 (budgetMib `div` 3400)))
