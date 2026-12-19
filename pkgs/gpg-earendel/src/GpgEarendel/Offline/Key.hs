-- | 使い始めた主鍵の鍵束への、鍵の操作。
module GpgEarendel.Offline.Key
  ( exportPublic
  , addSubkey
  , exportSecretSubkeys
  ) where

import Data.List qualified as L
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Offline.Error (OfflineError (..))
import GpgEarendel.Offline.Run (loopbackArgs, passphraseInput, runGpg, runGpgBytes)
import GpgEarendel.Offline.Session (Offline (..))
import GpgEarendel.Status (Status (..), parseStatuses)
import GpgEarendel.Subkey
  ( Algorithm
  , Capability
  , Expiration
  , algorithmArgument
  , expirationArgument
  , usageArgument
  )
import Himari

-- | 主鍵の証明書の公開鍵を、ASCII Armorで書き出す。
exportPublic :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Offline -> m ByteString
exportPublic offline =
  runGpgBytes offline.home "" ["--armor", "--export", convert offline.fingerprint]

-- | 主鍵に副鍵を足して、足した副鍵のフィンガープリントを返す。
--
-- 冪等ではなく、呼ぶたびに副鍵が増える。
-- 足した副鍵は、一覧の末尾を見るのではなく、gpgの状態の行の`KEY_CREATED`から取る。
addSubkey
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Offline
  -> Algorithm
  -> Capability
  -> Expiration
  -> m Text
addSubkey offline algorithm capability expiration = do
  out <-
    runGpg
      offline.home
      (passphraseInput offline.passphrase)
      ( loopbackArgs
          <> ["--status-fd", "1", "--quick-add-key", convert offline.fingerprint]
          <> [ algorithmArgument algorithm
             , usageArgument capability
             , expirationArgument expiration
             ]
      )
  statuses <- parseStatuses out
  case [created | KeyCreated created <- statuses] of
    [created] -> pure created
    _ -> throwM (CreatedKeyNotReported out)

-- | 副鍵の秘密鍵を、ASCII Armorでファイルへ書き出す。
--
-- 書き出したものは主鍵と同じパスフレーズで保護されたままになる。
-- ファイルはgpgが本人しか読めない権限で作る。
-- gpgはbatchでは既にあるファイルを黙って上書きし、無い鍵を頼まれても成功で終わるので、
-- 前後でこちらが確かめる。
exportSecretSubkeys
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Offline -> FilePath -> [Text] -> m ()
exportSecretSubkeys offline output fingerprints = do
  outputExists <- doesPathExist output
  when outputExists (throwM (OutputExists output))
  -- 末尾の`!`が無いと、gpgが同じ主鍵の他の副鍵まで書き出す。
  void
    ( runGpgBytes
        offline.home
        (passphraseInput offline.passphrase)
        ( loopbackArgs
            <> ["--armor", "--output", output, "--export-secret-subkeys"]
            <> fmap (\f -> convert f <> "!") fingerprints
        )
    )
  exported <- doesFileExist output
  records <-
    if exported
      then runGpg offline.home "" ["--with-colons", "--show-keys", output] >>= parseRecords
      else pure []
  let actual =
        [ field 10 r
        | (p, r) <- zip records (drop 1 records)
        , p.kind == "ssb"
        , r.kind == "fpr"
        ]
  unless (L.sort actual == L.sort fingerprints) do
    throwM (UnexpectedExport output fingerprints actual)
