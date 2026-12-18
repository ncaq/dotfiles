-- | プロキシが返すCONNECTの応答の読み取り。
module MuseTunnelConnect.Response
  ( Progress (..)
  , progress
  , maxHeadLength
  ) where

import Data.ByteString qualified as B
import Data.Text.Encoding (decodeUtf8Lenient)
import Himari
import MuseTunnelConnect.Failure (TunnelFailure (..))
import Text.Megaparsec hiding (many, some)
import Text.Megaparsec.Byte (char, string)
import Text.Megaparsec.Byte.Lexer qualified as L

type Parser = Parsec Void ByteString

-- | 受信済みのバイト列から分かる、応答の読み取りの進み具合。
data Progress
  = -- | ヘッダがまだ終わっていない。続きを受信する必要がある。
    Incomplete
  | -- | トンネルが開いた。ヘッダの後ろに続けて届いていた、宛先からのバイト列を持つ。
    Established ByteString
  deriving stock (Eq, Show)

-- | 応答のヘッダとして受け付ける長さの上限。
--
-- 応答を返さない相手にバイト列を溜め続けないためのもので、
-- CONNECTの応答のヘッダは普通は数百バイトに収まる。
maxHeadLength :: Int
maxHeadLength = 16 * 1024

-- | 受信済みのバイト列を読んで、トンネルが開いたかを確かめる。
--
-- ヘッダが終わっていれば状態行を読み、2xxならトンネルが開いたものとする。
-- CONNECTへの成功の応答には本文が無いので、ヘッダの後ろは全て宛先からのバイト列である。
--
-- 2xx以外の時と、読めない時と、上限の長さを超えた時は、`TunnelFailure`を投げる。
progress :: (MonadThrow m) => ByteString -> m Progress
progress received = case B.breakSubstring terminator received of
  (_, "")
    | B.length received > maxHeadLength -> throwM OversizedResponse
    | otherwise -> pure Incomplete
  (headers, rest) -> do
    (status, reason) <-
      either
        (throwM . MalformedResponse . convert . errorBundlePretty)
        pure
        (runParser statusLine "" (headers <> "\r\n"))
    if 200 <= status && status < 300
      then pure (Established (B.drop (B.length terminator) rest))
      else throwM (Rejected status reason)
 where
  terminator = "\r\n\r\n"

-- | 応答のヘッダの全体を読んで、状態行の状態コードと理由の句を返す。
--
-- 状態行より後ろのヘッダは使わないので読み捨てる。
statusLine :: Parser (Int, Text)
statusLine = do
  void (string "HTTP/1.")
  void (L.decimal :: Parser Int)
  void (char space)
  status <- L.decimal
  reason <- option "" (char space *> takeWhileP (Just "reason phrase") (/= carriageReturn))
  void (string "\r\n")
  void takeRest
  eof
  pure (status, decodeUtf8Lenient reason)
 where
  space = 0x20
  carriageReturn = 0x0d
