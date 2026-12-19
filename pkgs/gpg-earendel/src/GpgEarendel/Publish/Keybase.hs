-- | Keybaseに載せた公開鍵の更新。
--
-- `keybase pgp update`は、公開鍵をファイルからではなくgpgの鍵束から読んで送る。
-- 鍵束が公開鍵のファイルより古いと古いものを送ってしまうので、送る前に鍵束を確かめる。
-- 鍵束を一時的なものへ差し替えることはしない。
-- gpgを呼ぶのは常駐している側で、こちらから環境変数で差し替えても届かないためである。
module GpgEarendel.Publish.Keybase
  ( publishToKeybase
  ) where

import Data.ByteString qualified as B
import Data.Text qualified as T
import GpgEarendel.Gpg (noveltiesOver)
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.Tool (runTool)
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import GpgEarendel.Status (Novelty (..), noveltyName)
import Himari

-- | 鍵束にある公開鍵を、Keybaseへ送る。
publishToKeybase
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => FilePath
  -> Maybe FilePath
  -- ^ Keybaseが公開鍵を読む鍵束。`Nothing`なら普段の鍵束。
  -> Bool
  -> Target
  -> m Outcome
publishToKeybase keybase keyringHome dryRun target = do
  -- Keybaseはフィンガープリントを小文字で表す。
  let fingerprint = convert (T.toLower target.fingerprint)
  current <- runTool keybase ["pgp", "export", "-q", fingerprint]
  -- 載っていなければ何も出ない。
  missing <-
    if B.null current
      then pure [NewCertificate]
      else noveltiesOver current target.path
  if null missing
    then pure AlreadyCurrent
    else do
      refuseBehind keyringHome target
      if dryRun
        then pure WouldUpdate
        else do
          logInfoN ("Keybaseに無いもの: " <> convert (unwords (fmap noveltyName missing)))
          Updated <$ runTool keybase ["pgp", "update", fingerprint]

-- | 鍵束に、公開鍵のファイルにあるものが無ければ止まる。
refuseBehind
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Maybe FilePath -> Target -> m ()
refuseBehind keyringHome target = do
  -- 鍵束に無い鍵を書き出させても、gpgは何も出さずに成功する。
  exported <-
    runTool
      "gpg"
      ( ["--batch", "--no-autostart"]
          <> foldMap (\home -> ["--homedir", home]) keyringHome
          <> ["--export", convert target.fingerprint]
      )
  behind <-
    if B.null exported
      then pure [NewCertificate]
      else noveltiesOver exported target.path
  unless (null behind) (throwM (KeyringBehind behind))
