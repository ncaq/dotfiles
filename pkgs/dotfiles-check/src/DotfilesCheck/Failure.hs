-- | 想定している失敗の型。
module DotfilesCheck.Failure
  ( CachedOutputFailure (..)
  , FlakeInputFailure (..)
  , MemoryFailure (..)
  , Niks3Failure (..)
  , NixConfigFailure (..)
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
  deriving stock (Eq, Show)

instance Exception CachedOutputFailure where
  displayException = \case
    ResultFileUnreadable path err ->
      "nix-fast-buildの結果ファイルを読めませんでした: " <> path <> ": " <> err

-- | flakeのinputのソースを登録できなかった。
newtype FlakeInputFailure
  = -- | `nix flake archive --json`の出力を読めなかった。aesonの説明。
    ArchiveOutputUnreadable String
  deriving stock (Eq, Show)

instance Exception FlakeInputFailure where
  displayException = \case
    ArchiveOutputUnreadable err ->
      "nix flake archive --jsonの出力を読めませんでした: " <> err

-- | 子のnixのプロセスへ渡す設定を決められなかった。
newtype NixConfigFailure
  = -- | `nix store info --json`の出力を読めなかった。aesonの説明。
    StoreInfoUnreadable String
  deriving stock (Eq, Show)

instance Exception NixConfigFailure where
  displayException = \case
    StoreInfoUnreadable err ->
      "nix store info --jsonの出力を読めませんでした: " <> err

-- | niks3のサーバに登録済みかを確かめられなかった。
data Niks3Failure
  = -- | 登録するものがstoreパスとして読めなかった。
    StorePathUnreadable Text
  | -- | narinfoを問い合わせて、あるとも無いとも言えない応答が返った。URLとステータスコード。
    NarinfoUnexpectedStatus Text Int
  deriving stock (Eq, Show)

instance Exception Niks3Failure where
  displayException = \case
    StorePathUnreadable path ->
      "登録するものがstoreパスとして読めませんでした: " <> convert path
    NarinfoUnexpectedStatus url status ->
      "narinfoの問い合わせに想定外の応答が返りました: " <> convert url <> ": " <> show status
