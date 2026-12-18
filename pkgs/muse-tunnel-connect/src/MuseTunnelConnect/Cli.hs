-- | 引数と環境変数からの設定の読み取りと、結果の終了コードへの変換。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
module MuseTunnelConnect.Cli
  ( run
  , runWith
  , tunnelPort
  ) where

import Himari
import MuseTunnelConnect.Destination (destinationFrom)
import MuseTunnelConnect.Failure (ConfigFailure, TunnelFailure)
import MuseTunnelConnect.Proxy (proxyFrom)
import MuseTunnelConnect.Tunnel (Streams (..), tunnel)
import Network.Socket (PortNumber)

-- | ランタイムのtailnet用のプロキシが待ち受けているポート。
--
-- `HTTPS_PROXY`が指す普通のプロキシと同じホストの、別のポートにある。
tunnelPort :: PortNumber
tunnelPort = 3130

-- | プロセスの引数と環境変数を設定として、標準入力と標準出力をトンネルに繋ぐ。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => m ()
run = do
  arguments <- getArgs
  environment <- getEnvironment
  runWith
    tunnelPort
    Streams{input = stdin, output = stdout}
    (\name -> convert <$> lookup (convert name) environment)
    (convert <$> arguments)

-- | プロキシのポートと、手前側と、環境変数を引く関数と、引数を受け取って、トンネルに繋ぐ。
--
-- 設定が誤っている時と、トンネルを開けなかったか中継を続けられなかった時は、
-- 理由をログに出して`ExitFailure 1`にする。
runWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => PortNumber
  -> Streams
  -> (Text -> Maybe Text)
  -> [Text]
  -> m ()
runWith port streams lookupVariable arguments =
  handle (report @ConfigFailure) . handle (report @TunnelFailure) $ do
    destination <- destinationFrom arguments
    proxy <- proxyFrom lookupVariable
    tunnel streams port proxy destination

-- | 想定している失敗を、ログに出して`ExitFailure 1`にする。
report :: forall e m a. (Exception e, MonadLogger m, MonadThrow m) => e -> m a
report failure = do
  logErrorN (convert (displayException failure))
  throwM (ExitFailure 1)
