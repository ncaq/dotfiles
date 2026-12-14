-- | テストに共通する道具。
module Fixture
  ( shouldReturn
  ) where

import Himari
import Test.Sandwich (shouldBe)

-- | 実行した結果を期待する値と比べる。
--
-- sandwichには無いので足す。
shouldReturn :: (Eq a, HasCallStack, MonadIO m, Show a) => m a -> a -> m ()
shouldReturn action expected = action >>= (`shouldBe` expected)

infix 1 `shouldReturn`
