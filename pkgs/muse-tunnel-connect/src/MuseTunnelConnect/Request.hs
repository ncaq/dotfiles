-- | プロキシへ送るCONNECTのリクエスト。
module MuseTunnelConnect.Request
  ( connectRequest
  ) where

import Data.ByteString.Base64 qualified as Base64
import Himari
import MuseTunnelConnect.Destination (Destination, authority)
import MuseTunnelConnect.Proxy (Credentials (..))

-- | 宛先へのトンネルを求めるリクエストを組み立てる。
--
-- 認証情報があれば、Basic認証の`Proxy-Authorization`ヘッダを付ける。
connectRequest :: Destination -> Maybe Credentials -> ByteString
connectRequest destination credentials =
  mconcat
    [ "CONNECT " <> target <> " HTTP/1.1\r\n"
    , "Host: " <> target <> "\r\n"
    , foldMap authorization credentials
    , "\r\n"
    ]
 where
  target = convert (authority destination)
  authorization (Credentials raw) = "Proxy-Authorization: Basic " <> Base64.encode raw <> "\r\n"
