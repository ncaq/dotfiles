-- | テストで共有する、偽のプロキシ。
module Fixture
  ( variables
  , proxyUrl
  , withProxy
  , withClosedPort
  , loopbackAddress
  , receiveHead
  , echo
  ) where

import Data.ByteString qualified as B
import Data.List.NonEmpty qualified as NE
import Himari
import Network.Socket
  ( AddrInfo (..)
  , AddrInfoFlag (AI_NUMERICHOST)
  , Family (AF_INET6)
  , PortNumber
  , SockAddr (SockAddrInet6)
  , Socket
  , SocketType (Stream)
  , accept
  , bind
  , close
  , defaultHints
  , defaultProtocol
  , getAddrInfo
  , socket
  , socketPort
  )
import Network.Socket qualified as Socket
import Network.Socket.ByteString (recv, sendAll)

-- | 連想リストを、環境変数を引く関数にする。
variables :: [(Text, Text)] -> Text -> Maybe Text
variables = flip lookup

-- | 偽のプロキシを指す`HTTPS_PROXY`の値。
--
-- ポートは使われないので、偽のプロキシが待ち受けていないものを書いている。
-- パスワードはパーセントエンコードが要る`p@ss`である。
proxyUrl :: Text
proxyUrl = "http://user:p%40ss@[::1]:8080"

-- | 接続を1つだけ受け付ける偽のプロキシをループバックの空いているポートに立てて、そのポートを渡す。
--
-- 受け付けた接続は、渡された関数が終わったら閉じる。
withProxy :: (MonadUnliftIO m) => (Socket -> IO ()) -> (PortNumber -> m a) -> m a
withProxy serve action =
  bracket (liftIO openListener) (liftIO . close) \listener ->
    withAsync (liftIO (bracket (fst <$> accept listener) close serve)) \_ ->
      liftIO (socketPort listener) >>= action
 where
  openListener =
    bracketOnError openBound close \listener -> do
      -- himariが再exportしている`MonadWriter`の`listen`と衝突するので、修飾して呼ぶ。
      Socket.listen listener 1
      pure listener

-- | ループバックの空いているポートにbindしたソケットを開く。まだ待ち受けてはいない。
openBound :: IO Socket
openBound =
  bracketOnError (socket AF_INET6 Stream defaultProtocol) close \bound -> do
    bind bound (SockAddrInet6 0 0 (0, 0, 0, 1) 0)
    pure bound

-- | 誰も待ち受けていないポートを渡す。接続は拒否される。
--
-- bindだけして待ち受けないソケットを、渡した処理の間は閉じずに持つ。
-- 閉じた後のポートを使うと、接続するまでの間に他のテストやプロセスが同じ番号を掴むことがある。
withClosedPort :: (MonadUnliftIO m) => (PortNumber -> m a) -> m a
withClosedPort action =
  bracket (liftIO openBound) (liftIO . close) \bound -> liftIO (socketPort bound) >>= action

-- | ループバックの指定のポートを指す、接続先のアドレス。
loopbackAddress :: (MonadIO m) => PortNumber -> m AddrInfo
loopbackAddress port =
  liftIO
    ( NE.head
        <$> getAddrInfo
          (Just defaultHints{addrFlags = [AI_NUMERICHOST], addrSocketType = Stream})
          (Just "::1")
          (Just (show port))
    )

-- | リクエストのヘッダが終わるまで受信して、受信したバイト列を返す。
receiveHead :: Socket -> IO ByteString
receiveHead connection = go mempty
 where
  go received
    | "\r\n\r\n" `B.isInfixOf` received = pure received
    | otherwise = do
        chunk <- recv connection 4096
        if B.null chunk then pure received else go (received <> chunk)

-- | 相手が送る方向を閉じるまで、受信したバイト列をそのまま送り返す。
echo :: Socket -> IO ()
echo connection = do
  chunk <- recv connection 4096
  unless (B.null chunk) (sendAll connection chunk *> echo connection)
