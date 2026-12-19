-- | 公開鍵のファイルと主鍵の鍵束にある証明書の、読み取りと突き合わせ。
module GpgEarendel.Issue.Record
  ( readSingleCertificate
  , readOfflineCertificate
  , regenerateJson
  , staleSubkeys
  , liveSubkeys
  , fingerprintsOf
  , normalizeFingerprint
  ) where

import Data.Char (isSpace)
import Data.Text qualified as T
import GpgEarendel.Certificate (Certificate (..), Keyring (..), PublicKey (..))
import GpgEarendel.Gpg (loadVerifiers, readKeyring)
import GpgEarendel.Issue.Error (IssueError (..))
import GpgEarendel.Json (encodeKeyring, jsonPath)
import GpgEarendel.Offline (Offline, exportPublic)
import Himari

-- | フィンガープリントを、gpgが出す空白の無い大文字の形に揃える。
normalizeFingerprint :: Text -> Text
normalizeFingerprint = T.toUpper . T.filter (not . isSpace)

-- | 公開鍵のファイルにある副鍵のうち、主鍵の鍵束の状態の方が古いもの。
--
-- 主鍵の鍵束に無い副鍵と、公開鍵のファイルでは失効しているのに主鍵の鍵束では失効していない副鍵。
-- 主鍵の鍵束から書き出して公開鍵のファイルを上書きすると、その副鍵や失効が消えてしまう。
staleSubkeys :: Certificate -> Certificate -> [Text]
staleSubkeys published offline =
  [ key.fingerprint
  | key <- published.subkeys
  , case find (\(k :: PublicKey) -> k.fingerprint == key.fingerprint) offline.subkeys of
      Nothing -> True
      Just offlineKey -> key.revoked && not offlineKey.revoked
  ]

-- | 失効していない副鍵。
liveSubkeys :: Certificate -> [PublicKey]
liveSubkeys certificate = filter (\(k :: PublicKey) -> not k.revoked) certificate.subkeys

fingerprintsOf :: [PublicKey] -> [Text]
fingerprintsOf = fmap (\(k :: PublicKey) -> k.fingerprint)

-- | 公開鍵のファイルを読んで、ただ1つの証明書を返す。
readSingleCertificate
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> m Certificate
readSingleCertificate path = do
  keyring <- loadVerifiers [] >>= (`readKeyring` path)
  singleCertificate path keyring

singleCertificate :: (MonadThrow m) => FilePath -> Keyring -> m Certificate
singleCertificate path keyring = case keyring.certificates of
  [certificate] -> pure certificate
  certificates -> throwM (NotSingleCertificate path (length certificates))

-- | 主鍵の鍵束にある証明書を読む。
readOfflineCertificate
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Offline -> m Certificate
readOfflineCertificate offline = withSystemTempDirectory "gpg-earendel-offline" \directory -> do
  let path = directory </> "public-key.asc"
  exportPublic offline >>= writeBinaryFile path
  readSingleCertificate path

-- | 公開鍵のファイルから、隣のJSONを生成し直す。
regenerateJson :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> m Certificate
regenerateJson path = do
  output <- maybe (throwM (PublicKeyIsJson path)) pure (jsonPath path)
  keyring <- loadVerifiers [] >>= (`readKeyring` path)
  writeBinaryFileDurableAtomic output (encodeKeyring keyring)
  singleCertificate path keyring
