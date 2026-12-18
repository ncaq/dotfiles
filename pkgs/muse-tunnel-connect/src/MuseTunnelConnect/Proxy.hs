-- | CONNECTを送る相手のプロキシ。環境変数`HTTPS_PROXY`から受け取る。
--
-- `HTTPS_PROXY`は`http://ユーザ:パスワード@ホスト:ポート`の形で、
-- 使うのはホストと認証情報だけである。
-- tailnet用のプロキシは同じホストの別のポートで待ち受けているので、ポートは読まない。
module MuseTunnelConnect.Proxy
  ( ProxyServer (..)
  , Credentials (..)
  , proxyFrom
  , resolvableName
  ) where

import Data.Text qualified as T
import Himari
import MuseTunnelConnect.Failure (ConfigFailure (..))
import Text.URI
  ( Authority (..)
  , RText
  , RTextLabel (Host)
  , URI (..)
  , UserInfo (..)
  , mkURI
  , unRText
  )

-- 型の名前は、himariが再exportしている`Data.Proxy`の`Proxy`と衝突しないものにしている。
data ProxyServer = ProxyServer
  { host :: RText 'Host
  , credentials :: Maybe Credentials
  }
  deriving stock (Eq, Show)

-- | プロキシのBasic認証に使う、`ユーザ:パスワード`の形のバイト列。
--
-- ログや例外の表示に漏れないように、`Show`は中身を出さない。
newtype Credentials = Credentials ByteString
  deriving stock (Eq)

instance Show Credentials where
  show _ = "Credentials <redacted>"

-- | 環境変数を引く関数からプロキシを組み立てる。空は無いのと同じに扱う。
--
-- URLの解釈はmodern-uriに任せる。認証情報のパーセントエンコードもそこで解かれる。
--
-- 揃わない時は`ConfigFailure`を投げる。
-- modern-uriの失敗は読めなかった値を持っていて、値は認証情報を含むことがあるので、
-- 失敗の中身は捨てて`InvalidProxyUrl`にする。
proxyFrom :: (MonadThrow m) => (Text -> Maybe Text) -> m ProxyServer
proxyFrom lookupVariable = do
  value <- maybe (throwM MissingProxy) pure (mfilter (/= mempty) (lookupVariable "HTTPS_PROXY"))
  maybe (throwM InvalidProxyUrl) pure do
    URI{uriAuthority = Right Authority{authUserInfo, authHost}} <- mkURI value
    -- URIのホストは空でもよいので、空は除く。
    host <- mfilter ((/= mempty) . unRText) (Just authHost)
    pure ProxyServer{host, credentials = credentialsFrom <$> authUserInfo}
 where
  credentialsFrom UserInfo{uiUsername, uiPassword} =
    Credentials (convert (unRText uiUsername <> ":" <> foldMap unRText uiPassword))

-- | 名前解決に渡せる形のホスト。
--
-- URIのホストはIPv6のアドレスを角括弧で囲んで持つが、名前解決には囲まずに渡す。
resolvableName :: RText 'Host -> Text
resolvableName host = fromMaybe name (T.stripPrefix "[" name >>= T.stripSuffix "]")
 where
  name = unRText host
