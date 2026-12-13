-- | CPUのコアの構成と、SoCの商品名。
module AndroidFetchHardware.Cpu
  ( Cluster (..)
  , clusters
  , formatClusters
  , socName
  ) where

import AndroidFetchHardware.Parser (Parser)
import Data.Char (isSpace)
import Data.List qualified as L
import Data.Text qualified as T
import Himari
import Text.Megaparsec (eof, takeWhileP)
import Text.Megaparsec.Char (hspace1)
import Text.Megaparsec.Char.Lexer qualified as Lexer
import Text.Printf (printf)

-- | cpufreqのpolicy1つ分のコアのまとまり。
-- 最大周波数が同じでもpolicyが別なら、別のまとまりとして出る。
data Cluster = Cluster
  { maxFrequencyKhz :: Int
  , cores :: Int
  }
  deriving (Eq, Show)

-- | policyごとに1行の、`3532800 0 1 2 3 4 5`のような最大周波数とコア番号の並び。
--
-- 途中の行を読めなかった時に、そこまでのコアだけで数えてしまわないように、
-- 全ての行を読めた時だけ成功する。
clusters :: Parser [Cluster]
clusters = some cluster <* eof
 where
  cluster =
    Cluster
      <$> Lexer.decimal
      <*> (length <$> some (hspace1 *> (Lexer.decimal :: Parser Int)))
      <* takeWhileP Nothing isSpace

-- | `(8) 2x 4.47 GHz + 6x 3.53 GHz`のように、速いコアから並べる。
formatClusters :: [Cluster] -> Text
formatClusters found =
  "("
    <> T.show (sum ((.cores) <$> found))
    <> ") "
    <> T.intercalate " + " (formatCluster <$> L.sortOn (Down . (.maxFrequencyKhz)) found)
 where
  formatCluster c =
    T.show c.cores
      <> "x "
      <> T.pack (printf "%.2f" (fromIntegral c.maxFrequencyKhz / 1e6 :: Double))
      <> " GHz"

-- | SoCの型番から商品名を引く。
--
-- 商品名は端末のどこにも書かれていないので、持っている端末の分を手で持つ。
-- 知らない型番は`Nothing`になるので、呼ぶ側が型番のまま出して知らせる。
socName :: Text -> Maybe Text
socName part = lookup part socNames

socNames :: [(Text, Text)]
socNames =
  [ ("MT6993", "MediaTek Dimensity 9500")
  , ("SM8550-AC", "Qualcomm Snapdragon 8 Gen 2 for Galaxy")
  , ("SM8750-AC", "Qualcomm Snapdragon 8 Elite for Galaxy")
  ]
