-- | 容量の書き方。
module AndroidFetchHardware.Size
  ( formatKib
  ) where

import Data.Text qualified as T
import Himari
import Text.Printf (printf)

-- | fastfetchに合わせて2進接頭辞で書く。
formatKib :: Int -> Text
formatKib kib
  | gib >= 1024 = T.pack (printf "%.2f TiB" (gib / 1024))
  | otherwise = T.pack (printf "%.2f GiB" gib)
 where
  gib = fromIntegral kib / 1024 / 1024 :: Double
