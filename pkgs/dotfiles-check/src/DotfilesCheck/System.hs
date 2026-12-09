-- | 今のマシンのNixのsystem。
module DotfilesCheck.System
  ( currentSystem
  ) where

import Himari
import System.Info (arch, os)

-- | 今のマシンのNixのsystemの名前。`x86_64-linux`のような形である。
--
-- flakeの評価は純粋で今のシステムを知れないので、評価する属性を指定するために使う。
--
-- この実行ファイルをビルドした対象のシステムを返す。
-- `nix run`は今のシステムの`packages`を選ぶので、それが今のマシンのシステムになる。
-- 対応しているx86_64とaarch64のLinuxでは、GHCの呼び方がNixの呼び方と一致する。
currentSystem :: Text
currentSystem = convert (arch <> "-" <> os)
