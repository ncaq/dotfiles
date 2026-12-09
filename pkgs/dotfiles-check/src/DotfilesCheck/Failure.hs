-- | 想定している失敗の型。
module DotfilesCheck.Failure
  ( MemoryFailure (..)
  ) where

import Himari

-- | 使えるメモリを調べられなかった。
data MemoryFailure
  = -- | `/proc/meminfo`に`MemTotal`の行が無かった。
    MemTotalNotFound
  deriving stock (Eq, Show)

instance Exception MemoryFailure where
  displayException = \case
    MemTotalNotFound -> "/proc/meminfoから搭載メモリ(MemTotal)を読めませんでした"
