-- | トンネルの宛先。sshの`ProxyCommand`の`%h`と`%p`として引数で受け取る。
module MuseTunnelConnect.Destination
  ( Destination (..)
  , destinationFrom
  , authority
  ) where

import Data.Bits (toIntegralSized)
import Himari
import MuseTunnelConnect.Failure (ConfigFailure (..))
import Text.Megaparsec (Parsec, parseMaybe)
import Text.Megaparsec.Char.Lexer qualified as L
import Text.URI (RText, RTextLabel (Host), mkHost, unRText)

data Destination = Destination
  { host :: RText 'Host
  -- ^ URIのホストとして検証済みの宛先。IPv6のアドレスは角括弧で囲んだ形で持つ。
  , port :: Word16
  }
  deriving stock (Eq, Show)

-- | 引数から宛先を組み立てる。
--
-- ホストはそのままCONNECTのリクエストの行へ書くので、
-- URIのホストとして読めるものだけを通して、空白や改行でヘッダを足せないようにする。
--
-- 読めない時は`ConfigFailure`を投げる。
destinationFrom :: (MonadThrow m) => [Text] -> m Destination
destinationFrom = \case
  [host, port] -> Destination <$> hostFrom host <*> portFrom port
  arguments -> throwM (InvalidArguments arguments)
 where
  -- sshはIPv6のアドレスを角括弧で囲まずに渡すので、そのまま読めなければ囲んで読み直す。
  -- URIのホストは空でもよいので、空は先に除く。
  hostFrom host =
    maybe (throwM (InvalidDestinationHost host)) pure do
      present <- mfilter (/= mempty) (Just host)
      mkHost present <|> mkHost ("[" <> present <> "]")
  portFrom port =
    maybe (throwM (InvalidDestinationPort port)) pure do
      number <- parseMaybe (L.decimal :: Parsec Void Text Integer) port
      mfilter (/= 0) (toIntegralSized number)

-- | CONNECTのリクエストに書く`ホスト:ポート`の形。
authority :: Destination -> Text
authority destination = unRText destination.host <> ":" <> convert (show destination.port)
