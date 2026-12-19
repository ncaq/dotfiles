-- | Keybaseに載せた公開鍵の更新。
--
-- `keybase pgp update`は、公開鍵をファイルからではなくgpgの鍵束から読んで送る。
-- 鍵束が公開鍵のファイルより古いと古いものを送ってしまうので、送る前に鍵束を確かめる。
-- 鍵束を一時的なものへ差し替えることはしない。
-- gpgを呼ぶのは常駐している側で、こちらから環境変数で差し替えても届かないためである。
module GpgEarendel.Publish.Keybase
  ( KeybaseClient (..)
  , keybaseClient
  , publishToKeybase
  ) where

import Data.ByteString qualified as B
import Data.Text qualified as T
import GpgEarendel.Gpg (noveltiesOver)
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.Tool (runTool)
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import GpgEarendel.Status (Novelty (..), noveltyName)
import Himari

-- | Keybaseに載せた公開鍵への操作。引数はどれも主鍵のフィンガープリント。
--
-- 本物は`keybaseClient`で、テストでは偽のものへ差し替える。
data KeybaseClient m = KeybaseClient
  { published :: Text -> m (Maybe ByteString)
  -- ^ Keybaseに載っている公開鍵。載っていなければ`Nothing`。
  , keyring :: Text -> m (Maybe ByteString)
  -- ^ Keybaseが読む鍵束にある公開鍵。鍵束に無ければ`Nothing`。
  , update :: Text -> m ()
  -- ^ 鍵束にある公開鍵を、Keybaseへ送る。
  }

-- | `keybase`と、普段の鍵束の`gpg`を呼ぶ本物の操作。
keybaseClient :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> KeybaseClient m
keybaseClient keybase =
  KeybaseClient
    { -- 載っていない鍵を書き出させると、`keybase`は`No matching keys found`と言って失敗する。
      -- 他の失敗と見分ける手掛かりは、この文しか無い。
      published = \fingerprint ->
        try (runTool keybase ["pgp", "export", "-q", lower fingerprint]) >>= \case
          Right exported -> pure (nonEmpty' exported)
          Left (ToolFailed _ _ _ message)
            | "No matching keys found" `T.isInfixOf` message -> pure Nothing
          Left failure -> throwM failure
    , -- 鍵束に無い鍵を書き出させても、gpgは何も出さずに成功する。
      keyring = \fingerprint ->
        nonEmpty' <$> runTool "gpg" ["--batch", "--no-autostart", "--export", convert fingerprint]
    , update = \fingerprint -> void (runTool keybase ["pgp", "update", lower fingerprint])
    }
 where
  -- Keybaseはフィンガープリントを小文字で表す。
  lower = convert . T.toLower
  nonEmpty' bytes = if B.null bytes then Nothing else Just bytes

-- | 鍵束にある公開鍵を、Keybaseへ送る。
publishToKeybase
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => KeybaseClient m -> Bool -> Target -> m Outcome
publishToKeybase client dryRun target = do
  -- `keybase pgp update`は既に載っている証明書しか更新できない。
  -- 載っていない証明書を載せるには`keybase pgp select`が要り、秘密鍵の扱いを人が決めることになる。
  missing <-
    client.published target.fingerprint
      >>= maybe (throwM NotOnKeybase) (`noveltiesOver` target.path)
  if null missing
    then pure AlreadyCurrent
    else do
      refuseBehind client target
      if dryRun
        then pure WouldUpdate
        else do
          logInfoN ("Keybaseに無いもの: " <> convert (unwords (fmap noveltyName missing)))
          Updated <$ client.update target.fingerprint

-- | 鍵束に、公開鍵のファイルにあるものが無ければ止まる。
refuseBehind
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => KeybaseClient m -> Target -> m ()
refuseBehind client target = do
  behind <-
    client.keyring target.fingerprint
      >>= maybe (pure [NewCertificate]) (`noveltiesOver` target.path)
  unless (null behind) (throwM (KeyringBehind behind))
