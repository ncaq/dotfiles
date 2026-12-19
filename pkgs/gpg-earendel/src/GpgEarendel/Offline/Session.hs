-- | 主鍵の鍵束を使い始めて、使い終える。
--
-- # agentを自分で起動する
--
-- gpg-vaultは`/etc/gnupg/gpg.conf`に`no-autostart`を書いていて、
-- これは`--homedir`を変えたgpgにも効く。
-- そのままではgpgがagentを起動せずに「agentが動いていない」と言って止まるので、
-- `gpgconf --launch`で先に起動しておく。
-- 終わる時には止める。
-- パスフレーズはこちらが持っていてagentのキャッシュに頼らないので、残しておく利点が無い。
--
-- # パスフレーズ
--
-- `GpgEarendel.Pinentry`で1回だけ受け取る。
-- 受け取った直後に主鍵の秘密鍵の書き出しを試して、誤っていれば聞き直す。
-- 鍵束を書き換える前に誤りに気付くためである。
module GpgEarendel.Offline.Session
  ( Offline (..)
  , withOffline
  ) where

import Data.Text.Encoding qualified as TE
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Gpg (gpgEnvironment)
import GpgEarendel.Offline.Error (OfflineError (..))
import GpgEarendel.Offline.Run (Home (..), loopbackArgs, passphraseInput, runGpg, runGpgRaw)
import GpgEarendel.Pinentry (Prompt (..), askPassphrase)
import GpgEarendel.Pinentry.Passphrase (Passphrase)
import GpgEarendel.Status (Status (..), errorCode, parseStatuses)
import Himari
import System.Process.Typed qualified as Process

-- | 使い始めた主鍵の鍵束。
--
-- `withOffline`だけが作る。
-- agentが動いていて、パスフレーズが正しいと確かめたものだけを渡すためである。
-- `GpgEarendel.Offline`からは構築子を公開しない。
data Offline = Offline
  { home :: Home
  , passphrase :: Passphrase
  , fingerprint :: Text
  -- ^ 主鍵のフィンガープリント。
  }

-- | パスフレーズを聞き直す回数の上限。
maxAttempts :: Int
maxAttempts = 3

-- | 鍵束のagentを起動し、パスフレーズを受け取って確かめてから、`action`を実行する。
--
-- `fingerprint`は主鍵のフィンガープリントで、その秘密鍵が鍵束に無ければ聞く前に止める。
withOffline
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => FilePath
  -- ^ 鍵束のディレクトリ。
  -> NonEmpty FilePath
  -- ^ pinentryのプログラム。先頭から試し、起動できなければ次のものを使う。
  -> Text
  -> (Offline -> m a)
  -> m a
withOffline directory pinentry fingerprint action = do
  directoryExists <- doesDirectoryExist directory
  unless directoryExists (throwM (HomeNotFound directory))
  environment <- gpgEnvironment
  let home = Home{directory, environment}
      gpgconf verb =
        runProcess_
          ( Process.setEnv
              environment
              (proc "gpgconf" ["--homedir", directory, verb, "gpg-agent"])
          )
  bracket_ (gpgconf "--launch") (gpgconf "--kill") do
    secrets <-
      try (runGpg home "" ["--with-colons", "--list-secret-keys", convert fingerprint])
        >>= \case
          Right out -> parseRecords out
          -- 鍵が無い時にgpgは失敗で終わる。
          Left OfflineGpgFailed{} -> pure []
          Left e -> throwM e
    -- 15番目の欄が`#`の行は、公開鍵だけがあって秘密鍵が無いことを表す。
    let hasSecret =
          or
            [ field 10 r == fingerprint && field 15 p /= "#"
            | (p, r) <- zip secrets (drop 1 secrets)
            , p.kind == "sec"
            , r.kind == "fpr"
            ]
    unless hasSecret (throwM (PrimarySecretNotFound directory fingerprint))
    passphrase <- verifiedPassphrase home pinentry fingerprint
    action Offline{home, passphrase, fingerprint}

-- | パスフレーズを受け取り、主鍵の秘密鍵の書き出しを試して確かめる。
--
-- 書き出したものは捨てる。
-- 誤っていれば、そのことを添えて聞き直す。
verifiedPassphrase
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Home
  -> NonEmpty FilePath
  -> Text
  -> m Passphrase
verifiedPassphrase home pinentry fingerprint = go maxAttempts Nothing
 where
  description = "主鍵" <> fingerprint <> "のパスフレーズ"
  go :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Int -> Maybe Text -> m Passphrase
  go remaining errorMessage
    | remaining <= 0 = throwM BadPassphrase
    | otherwise = do
        passphrase <- askPassphrase pinentry Prompt{description, errorMessage}
        let args =
              loopbackArgs
                <> ["--status-fd", "1", "--yes", "--output", "/dev/null"]
                <> ["--export-secret-keys", convert fingerprint <> "!"]
        (code, out, err) <- runGpgRaw home (passphraseInput passphrase) args
        statuses <- parseStatuses (TE.decodeUtf8Lenient out)
        if
          | code == ExitSuccess -> pure passphrase
          | isBadPassphrase statuses -> go (remaining - 1) (Just "パスフレーズが誤っています")
          | otherwise -> throwM (OfflineGpgFailed args code (TE.decodeUtf8Lenient err))

-- | gpgの状態の行に、パスフレーズの誤りを表す失敗があるか。
--
-- 失敗の種類が`GPG_ERR_BAD_PASSPHRASE`の11になる。
isBadPassphrase :: [Status] -> Bool
isBadPassphrase statuses = or [errorCode number == 11 | Failed _ number <- statuses]
