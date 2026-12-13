-- | 想定している失敗の型。
module DotfilesCheck.Failure
  ( CachedOutputFailure (..)
  , MemoryFailure (..)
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

-- | キャッシュ済みとして飛ばした属性の出力を登録できなかった。
data CachedOutputFailure
  = -- | `nix-fast-build`の結果ファイルを読めなかった。ファイルのパスとaesonの説明。
    ResultFileUnreadable FilePath String
  | -- | 結果ファイルの出力がstoreパスとして読めなかった。
    StorePathUnreadable Text
  | -- | narinfoを問い合わせて、あるとも無いとも言えない応答が返った。URLとステータスコード。
    NarinfoUnexpectedStatus Text Int
  deriving stock (Eq, Show)

instance Exception CachedOutputFailure where
  displayException = \case
    ResultFileUnreadable path err ->
      "nix-fast-buildの結果ファイルを読めませんでした: " <> path <> ": " <> err
    StorePathUnreadable path ->
      "結果ファイルの出力がstoreパスとして読めませんでした: " <> convert path
    NarinfoUnexpectedStatus url status ->
      "narinfoの問い合わせに想定外の応答が返りました: " <> convert url <> ": " <> show status
