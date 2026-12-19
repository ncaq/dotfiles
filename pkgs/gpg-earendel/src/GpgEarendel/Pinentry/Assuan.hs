-- | pinentryとのやり取りに使う、Assuanというプロトコルの読み書き。
--
-- 1行ずつ命令を送って応答を読む。
-- 形式はlibassuanのマニュアルに書かれている。
module GpgEarendel.Pinentry.Assuan
  ( Reply (..)
  , sendLine
  , readReply
  , refusalCode
  , escapeArgument
  , unescapeData
  ) where

import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as B8
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Himari

-- | 命令への応答。
data Reply
  = -- | `OK`。値は、それまでの`D`の行で届いた値を繋げたもの。
    Accepted ByteString
  | -- | `ERR`。値は、失敗の番号と説明。
    Refused ByteString
  | -- | 応答の途中で相手が終わった。
    Closed
  deriving stock (Eq, Show)

-- | 命令を1行送る。
sendLine :: (MonadIO m) => Handle -> Text -> m ()
sendLine peer line = liftIO (B.hPut peer (TE.encodeUtf8 line <> "\n") *> hFlush peer)

-- | 応答を、`OK`か`ERR`が来るまで読む。
--
-- `D`の行は値で、長い値は複数の行に分かれて来るので繋げる。
-- `S`の行と`#`の行は状態の知らせと注釈なので読み飛ばす。
readReply :: (MonadIO m) => Handle -> m Reply
readReply peer = go ""
 where
  go values = do
    eof <- liftIO (hIsEOF peer)
    if eof
      then pure Closed
      else do
        line <- B.dropWhileEnd (== 13) <$> liftIO (B8.hGetLine peer)
        if
          | Just value <- B.stripPrefix "D " line -> go (values <> unescapeData value)
          | line == "OK" || "OK " `B.isPrefixOf` line -> pure (Accepted values)
          | Just failure <- B.stripPrefix "ERR " line -> pure (Refused failure)
          | otherwise -> go values

-- | `ERR`の値から、失敗の種類を取り出す。
--
-- 先頭が`gpg-error`の番号で、番号の上位は失敗の出どころなので落とす。
refusalCode :: ByteString -> Maybe Int
refusalCode failure = (`mod` 65536) <$> readMay (B8.unpack (B.takeWhile (/= 32) failure))

-- | 命令の引数に書けない文字をパーセントで書く。
escapeArgument :: Text -> Text
escapeArgument = T.concatMap \case
  '%' -> "%25"
  '\n' -> "%0A"
  '\r' -> "%0D"
  c -> T.singleton c

-- | `D`の行の値のパーセントの書き方を戻す。
--
-- 16進数として読めないパーセントはそのまま残す。
unescapeData :: ByteString -> ByteString
unescapeData bytes = case B.break (== percent) bytes of
  (plain, rest) -> case B.uncons rest of
    Nothing -> plain
    Just (_, afterPercent)
      | Just byte <- hexByte (B.take 2 afterPercent) ->
          plain <> B.singleton byte <> unescapeData (B.drop 2 afterPercent)
      | otherwise -> plain <> B.singleton percent <> unescapeData afterPercent
 where
  percent = 37
  hexByte :: ByteString -> Maybe Word8
  hexByte pair = case traverse digitToIntMay (B8.unpack pair) of
    Just [high, low] -> Just (fromIntegral (high * 16 + low))
    _ -> Nothing
