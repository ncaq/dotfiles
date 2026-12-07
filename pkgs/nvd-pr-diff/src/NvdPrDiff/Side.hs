-- | 比較のどちら側か。
module NvdPrDiff.Side
  ( Side (..)
  , describe
  ) where

import Himari

data Side
  = Base
  | Head
  deriving stock (Eq, Show)

-- | ログや失敗の説明に出す呼び名。
describe :: Side -> Text
describe = \case
  Base -> "base"
  Head -> "PR"
