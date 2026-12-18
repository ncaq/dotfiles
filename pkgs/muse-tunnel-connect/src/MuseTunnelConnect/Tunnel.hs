-- | プロキシへの接続と、トンネルを開いた後の中継。
module MuseTunnelConnect.Tunnel
  ( Streams (..)
  , tunnel
  , connectFirst
  ) where

import Data.ByteString qualified as B
import Data.List.NonEmpty (NonEmpty ((:|)), nonEmpty)
import Himari
import MuseTunnelConnect.Destination (Destination)
import MuseTunnelConnect.Failure (TunnelFailure (..))
import MuseTunnelConnect.Proxy (ProxyServer (..), resolvableName)
import MuseTunnelConnect.Request (connectRequest)
import MuseTunnelConnect.Response (Progress (..), progress)
import MuseTunnelConnect.Settings (Settings (..))
import Network.Socket
  ( AddrInfo (..)
  , PortNumber
  , ShutdownCmd (ShutdownSend)
  , Socket
  , SocketType (Stream)
  , close
  , connect
  , defaultHints
  , getAddrInfo
  , openSocket
  , shutdown
  )
import Network.Socket.ByteString (recv, sendAll)

-- | トンネルの手前側。sshの`ProxyCommand`としては標準入力と標準出力である。
data Streams = Streams
  { input :: Handle
  -- ^ 宛先へ送るバイト列を読む。
  , output :: Handle
  -- ^ 宛先から届いたバイト列を書く。
  }

-- | プロキシの指定のポートへ接続して宛先へのトンネルを開き、手前側と宛先の間を中継する。
--
-- 宛先の側が閉じたら終わる。
-- 手前側の入力が終わった時は、送る方向だけを閉じて、宛先の側が閉じるのを待つ。
--
-- トンネルを開けなかった時と、中継の途中で入出力に失敗した時は、`TunnelFailure`を投げる。
tunnel
  :: (MonadThrow m, MonadUnliftIO m)
  => Settings
  -> Streams
  -> ProxyServer
  -> Destination
  -> m ()
tunnel settings streams proxy destination =
  bracket
    ( resolveProxy (resolvableName proxy.host) settings.port
        >>= connectFirst settings.connectTimeout
    )
    (liftIO . close)
    \socket -> do
      leftover <-
        within settings.responseTimeout
          . handleIO (throwM . HandshakeFailed . convert . displayException)
          $ do
            liftIO (sendAll socket (connectRequest destination proxy.credentials))
            receiveEstablished socket
      -- 上限は中継には掛けない。理由は`Settings`の`responseTimeout`に書いている。
      handleIO (throwM . Interrupted . convert . displayException) (relay streams socket leftover)

-- | CONNECTの応答を待つ処理が、上限のマイクロ秒までに終わらなければ`ResponseTimedOut`を投げる。
within :: (MonadThrow m, MonadUnliftIO m) => Int -> m a -> m a
within limit action = timeout limit action >>= maybe (throwM ResponseTimedOut) pure

-- | プロキシのホストとポートから、接続を試すアドレスの列を引く。
--
-- `getAddrInfo`は1つも引けない時に例外を投げるので、空でない列として受け取れる。
-- 引けなければ`Unresolvable`を投げる。
resolveProxy :: (MonadThrow m, MonadUnliftIO m) => Text -> PortNumber -> m (NonEmpty AddrInfo)
resolveProxy host port =
  handleIO
    (throwM . Unresolvable . convert . displayException)
    ( liftIO
        ( getAddrInfo
            (Just defaultHints{addrSocketType = Stream})
            (Just (convert host))
            (Just (show port))
        )
    )

-- | アドレスへ順に接続を試し、最初に繋がったソケットを返す。
--
-- 上限のマイクロ秒はアドレスごとに掛ける。
-- 全体に掛けると、最初のアドレスへの接続が返らない時に、
-- 次のアドレスを試さないまま時間を使い切ってしまう。
--
-- 全て繋がらなければ、最後のアドレスの結果を失敗として投げる。
-- 拒否されたなら`Unreachable`で、上限を超えたなら`ConnectTimedOut`である。
connectFirst :: (MonadThrow m, MonadUnliftIO m) => Int -> NonEmpty AddrInfo -> m Socket
connectFirst limit (address :| rest) =
  timeout limit (tryIO connectTo) >>= \case
    Just (Right socket) -> pure socket
    attempt -> case (nonEmpty rest, attempt) of
      (Just others, _) -> connectFirst limit others
      (Nothing, Just (Left exception)) ->
        throwM (Unreachable (convert (displayException exception)))
      (Nothing, _) -> throwM ConnectTimedOut
 where
  connectTo =
    liftIO
      ( bracketOnError
          (openSocket address)
          close
          (\socket -> socket <$ connect socket address.addrAddress)
      )

-- | CONNECTの応答のヘッダが終わるまで受信して、トンネルが開いたことを確かめる。
--
-- ヘッダの後ろに続けて届いていた、宛先からのバイト列を返す。
receiveEstablished :: (MonadIO m, MonadThrow m) => Socket -> m ByteString
receiveEstablished socket = go mempty
 where
  go received =
    progress received >>= \case
      Established leftover -> pure leftover
      Incomplete -> do
        chunk <- liftIO (recv socket chunkLength)
        when (B.null chunk) (throwM ProxyClosed)
        go (received <> chunk)

-- | 開いたトンネルと手前側の間で、両方向のバイト列を写し続ける。
--
-- 宛先から手前への方向が終わったら、手前から宛先への方向は読み取りの途中でも止めて終わる。
-- 逆に手前から宛先への方向が先に終わった時は、宛先から手前への方向が終わるのを待つ。
-- 宛先はまだ返すものを持っているかもしれないためである。
relay :: (MonadUnliftIO m) => Streams -> Socket -> ByteString -> m ()
relay streams socket leftover = do
  -- 相手は対話的に応答を待つので、溜めずにすぐ渡す。
  -- 読み書きは`ByteString`で行うので、文字コードや改行の変換は掛からない。
  for_ [streams.input, streams.output] (`hSetBuffering` NoBuffering)
  withAsync upstream \sending ->
    withAsync downstream \receiving ->
      waitEither sending receiving >>= either (const (wait receiving)) pure
 where
  upstream = do
    chunk <- liftIO (B.hGetSome streams.input chunkLength)
    if B.null chunk
      then liftIO (shutdown socket ShutdownSend)
      else liftIO (sendAll socket chunk) *> upstream
  downstream = do
    liftIO (B.hPut streams.output leftover)
    fix \continue -> do
      chunk <- liftIO (recv socket chunkLength)
      unless (B.null chunk) (liftIO (B.hPut streams.output chunk) *> continue)

-- | 一度に読むバイト数の上限。
chunkLength :: Int
chunkLength = 64 * 1024
