-- | 設定された全てのリポジトリの購読。
module GitRepoSubscribe.SubscribeAll
  ( subscribeAll
  ) where

import GitRepoSubscribe.Completion (Completion (..))
import GitRepoSubscribe.HostResolution (waitForHost)
import GitRepoSubscribe.Outcome (Outcome (..), skipWarning)
import GitRepoSubscribe.RemoteUrl (remoteHost)
import GitRepoSubscribe.Repository (Repository (..))
import GitRepoSubscribe.Subscribe (subscribe)
import Himari

-- | 全てのリポジトリを並列に購読して、名前ごとの結果を返す。
--
-- 1つのリポジトリが失敗しても、理由をログに出して他の購読は続ける。
--
-- 名前解決を待つ秒数を渡すと、それぞれのリポジトリは、
-- リモートのホストの名前が解決できるようになるまで待ってから購読する。
-- 待つのはリポジトリごとなので、手元のリモートや先に繋がったホストの購読は他を待たずに始まる。
-- 時間内に解決できなければ警告を出して、購読はそのまま試みる。
subscribeAll
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Maybe Int
  -- ^ 名前解決を待つ秒数。`Nothing`なら待たない。
  -> Map Text Repository
  -> m (Map Text Completion)
subscribeAll resolveTimeout repositories =
  pooledForConcurrently (imap (,) repositories) \(name, repository) -> do
    for_ resolveTimeout \seconds -> waitForRemote seconds name repository
    subscribeNamed name repository

-- | リモートのホストの名前が解決できるようになるまで待つ。
waitForRemote :: (MonadLogger m, MonadUnliftIO m) => Int -> Text -> Repository -> m ()
waitForRemote seconds name repository =
  for_ (remoteHost repository.remote) \host -> do
    resolved <- waitForHost seconds host
    unless resolved . logWarnN $
      "unable to resolve "
        <> host
        <> " within "
        <> convert (show seconds)
        <> " seconds; subscribing to "
        <> name
        <> " anyway."

-- | 1つのリポジトリを購読して、更新しなかった理由や失敗をログに出す。
--
-- 想定していない例外も含めて、失敗はこのリポジトリだけに留めて他の購読へ伝えない。
-- 説明はGit自身も標準エラー出力へ出しているが、
-- 並列に動くとどのリポジトリの話か分からないので、名前を付けて出し直す。
-- `SomeException`のままだと説明にバックトレースまで付くので、中身の例外の説明だけを出す。
subscribeNamed
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Text -> Repository -> m Completion
subscribeNamed name repository =
  tryAny (subscribe repository) >>= \case
    Right (Skipped reason) -> Completed (Skipped reason) <$ logWarnN (skipWarning repository reason)
    Right outcome -> pure (Completed outcome)
    Left (SomeException failure) ->
      Failed
        <$ logErrorN
          ("unable to subscribe to " <> name <> ": " <> convert (displayException failure))
