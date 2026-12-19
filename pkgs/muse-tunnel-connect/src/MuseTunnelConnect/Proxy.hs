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
-- `http://:パスワード@ホスト`のようにユーザ名が空の値は、
-- modern-uriの0.3では読めずに`InvalidProxyUrl`になり、1.0からは`:パスワード`として送る。
-- RFC 7617ではユーザ名が空でもBasic認証として正しいので、どちらの振る舞いでも構わず、版に任せている。
--
-- tailnet用のプロキシへは平文のTCPで繋いで認証情報を送るので、スキームは`http`だけを通す。
--
-- 揃わない時は`ConfigFailure`を投げる。
-- modern-uriの失敗は読めなかった値を持っていて、値は認証情報を含むことがあるので、
-- 失敗の中身は捨てて`InvalidProxyUrl`にする。
proxyFrom :: (MonadThrow m) => (Text -> Maybe Text) -> m ProxyServer
proxyFrom lookupVariable = do
  value <- maybe (throwM MissingProxy) pure (mfilter (/= mempty) (lookupVariable "HTTPS_PROXY"))
  (scheme, proxy) <-
    maybe (throwM InvalidProxyUrl) pure do
      URI{uriScheme, uriAuthority = Right Authority{authUserInfo, authHost}} <- mkURI value
      -- URIのホストは空でもよいので、空は除く。
      host <- mfilter ((/= mempty) . unRText) (Just authHost)
      let credentials = credentialsFrom <$> authUserInfo
      pure (unRText <$> uriScheme, ProxyServer{host, credentials})
  -- スキームはホストを持つURLとして読めた後に確かめる。
  -- `ユーザ:パスワード@ホスト`のようにスキームを書き忘れた値は、
  -- ユーザの部分がスキームとして読めてしまうが、ホストを持たないので先に弾かれて表示に出ない。
  -- modern-uriはスキームを小文字に揃えるので、大文字と小文字は区別されない。
  unless (scheme == Just "http") (throwM (UnsupportedProxyScheme scheme))
  pure proxy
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
