-- | holderへ配る秘密鍵の書き出し。
--
-- どのholderに何を配るかは`holders.json`が決め、書き出しはそれに従う。
-- 何度実行しても同じ鍵を書き出すので、発行の書き出しのやり直しにも、後からの配り直しにも使える。
module GpgEarendel.Export
  ( ExportOptions (..)
  , export
  , exportHeld
  , refuseExisting
  ) where

import Data.List qualified as L
import Data.Text qualified as T
import GpgEarendel.Certificate (Certificate (..), PublicKey (..))
import GpgEarendel.Holders (holdersPath, keysOf, readHolders)
import GpgEarendel.Issue.Error (IssueError (..))
import GpgEarendel.Issue.Record
  ( fingerprintsOf
  , liveSubkeys
  , readOfflineCertificate
  , readSingleCertificate
  , refuseStale
  )
import GpgEarendel.Offline (Offline, OfflineError (..), exportSecretSubkeys, withOffline)
import GpgEarendel.Pinentry (defaultPrograms)
import Himari

data ExportOptions = ExportOptions
  { home :: FilePath
  -- ^ 主鍵の秘密鍵を置いている鍵束のディレクトリ。
  , holder :: Text
  , output :: FilePath
  -- ^ holderの秘密鍵を書き出すファイル。
  , pinentry :: Maybe FilePath
  , holdersFile :: Maybe FilePath
  -- ^ `holders.json`のパス。無ければ公開鍵のファイルと同じディレクトリのものを使う。
  , publicKey :: FilePath
  -- ^ `key/ncaq-public-key.asc`のような公開鍵のファイル。
  }
  deriving stock (Eq, Show)

-- | holderが持っている副鍵の秘密鍵を、主鍵の鍵束からファイルへ書き出す。
export :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => ExportOptions -> m ()
export options = do
  refuseExisting options.output
  let holdersFile = fromMaybe (holdersPath options.publicKey) options.holdersFile
  published <- readSingleCertificate options.publicKey
  holders <- readHolders holdersFile
  keys <- maybe (throwM (UnknownHolder options.holder)) pure (keysOf options.holder holders)
  pinentry <- maybe defaultPrograms (pure . pure) options.pinentry
  withOffline options.home pinentry published.primaryKey.fingerprint \offline -> do
    refuseStale offline options.publicKey
    certificate <- readOfflineCertificate offline
    now <- liftIO getCurrentTime
    exportHeld offline options.holder options.output keys (liveSubkeys now certificate)

-- | 秘密鍵を書き出す先が既にあれば止まる。
--
-- 書き出す直前にも`exportSecretSubkeys`が確かめるが、
-- パスフレーズを聞いたり副鍵を足したりする前に気付けるように、最初にも確かめる。
refuseExisting :: (MonadIO m, MonadThrow m) => FilePath -> m ()
refuseExisting output = do
  exists <- doesPathExist output
  when exists (throwM (OutputExists output))

-- | `keys`のうち、主鍵の鍵束の今使える副鍵であるものの秘密鍵を書き出す。
--
-- holderは他の証明書の鍵や主鍵も持ち得るが、それらはこの鍵束から副鍵として書き出せないので除く。
-- 失効した副鍵と期限の切れた副鍵も、配っても使えないので除く。
exportHeld
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Offline
  -> Text
  -> FilePath
  -> [Text]
  -> [PublicKey]
  -- ^ 主鍵の鍵束の、今使える副鍵。
  -> m ()
exportHeld offline holder output keys live = do
  let (targets, skipped) = L.partition (`elem` fingerprintsOf live) keys
  for_ skipped \key ->
    logWarnN (key <> "は主鍵の鍵束の今使える副鍵ではないので書き出しません")
  when (null targets) (throwM (NothingToExport holder))
  exportSecretSubkeys offline output targets
  logInfoN (convert output <> "へ" <> holder <> "の秘密鍵を書き出しました: " <> T.unwords targets)
  logInfoN "書き出した秘密鍵は主鍵と同じパスフレーズで保護されています"
