-- | niks3のサーバへのstoreパスの登録。
--
-- niks3のサーバはバイナリキャッシュも同じURLで配っているので、
-- 登録済みかはそのURLのnarinfoへ問い合わせて確かめる。
-- 登録には`niks3 push`を使い、宛先と認証は`nix-fast-build`と同じ環境変数から読ませる。
module DotfilesCheck.Niks3
  ( missingPaths
  , narinfoUrl
  , pushPaths
  ) where

import Data.Text qualified as T
import DotfilesCheck.Failure (Niks3Failure (..))
import Himari
import Network.HTTP.Simple

-- | バイナリキャッシュのURLと、storeパスから、そのパスのnarinfoのURLを作る。
--
-- storeパスとして読めない時は`Nothing`にする。
narinfoUrl :: Text -> Text -> Maybe Text
narinfoUrl cache path = do
  name <- T.stripPrefix "/nix/store/" path
  let digest = T.takeWhile (/= '-') name
  guard (T.length digest == 32 && T.length name > 33)
  pure (T.dropWhileEnd (== '/') cache <> "/" <> digest <> ".narinfo")

-- | storeパスのうち、niks3のサーバにnarinfoが無いものを、元の順のまま返す。
missingPaths :: (MonadThrow m, MonadUnliftIO m) => Text -> [Text] -> m [Text]
missingPaths server paths = do
  absences <- pooledMapConcurrentlyN 16 isMissing paths
  pure [path | (path, absent) <- zip paths absences, absent]
 where
  isMissing path = do
    url <- maybe (throwM (StorePathUnreadable path)) pure (narinfoUrl server path)
    request <- setRequestMethod "HEAD" <$> parseRequest (convert url)
    status <- getResponseStatusCode <$> httpNoBody request
    case status of
      200 -> pure False
      404 -> pure True
      _ -> throwM (NarinfoUnexpectedStatus url status)

-- | 手元のストアにあるstoreパスを、クロージャごとniks3のサーバへ登録する。
pushPaths :: (MonadIO m, MonadThrow m) => [Text] -> m ()
pushPaths paths = do
  code <- runProcess (setStdout nullStream (proc "niks3" (convert <$> "push" : paths)))
  unless (code == ExitSuccess) (throwM code)
