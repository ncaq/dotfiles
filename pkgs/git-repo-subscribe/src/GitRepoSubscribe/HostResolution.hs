-- | リモートのホストの名前解決を待つ。
--
-- 起動した直後のように、まだ名前解決ができない時に購読すると、
-- リモートに届かないので全て更新を諦めてしまう。
-- 名前が解決できるようになるまで待ってから購読するために使う。
module GitRepoSubscribe.HostResolution
  ( waitForHost
  ) where

import Himari
import Network.Socket (AddrInfo, defaultHints, getAddrInfo)

-- | ホストの名前が解決できるようになるまで、指定の秒数を上限に待つ。解決できたかを返す。
--
-- 最初は短い間隔で確かめて、間隔を2秒まで広げていく。
-- 秒数は、マイクロ秒に直しても`Int`に収まる範囲で渡す。
waitForHost :: (MonadUnliftIO m) => Int -> Text -> m Bool
waitForHost seconds host = retrying policy (const (pure . not)) (const (resolves host))
 where
  policy =
    limitRetriesByCumulativeDelay
      (seconds * 1000000)
      (capDelay 2000000 (fullJitterBackoff 100000))

-- | ホストの名前が今解決できるか。
--
-- Gitと同じくNSSを通して引き、IPv6とIPv4のどちらかのアドレスが引ければよい。
-- ヒントを省くと`AI_ADDRCONFIG`が付いて、手元にアドレスの無いファミリの結果が除かれる。
-- 知りたいのは名前解決ができるかだけなので、何も付けないヒントを渡す。
resolves :: (MonadUnliftIO m) => Text -> m Bool
resolves host =
  isRight
    <$> tryIO
      (liftIO (getAddrInfo (Just defaultHints) (Just (convert host)) Nothing :: IO [AddrInfo]))
