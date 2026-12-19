-- | 公開鍵のファイルと主鍵の鍵束にある証明書の、読み取りと突き合わせ。
module GpgEarendel.Issue.Record
  ( readSingleCertificate
  , readOfflineCertificate
  , regenerateJson
  , refuseStale
  , liveSubkeys
  , fingerprintsOf
  , normalizeFingerprint
  ) where

import Data.Char (isSpace)
import Data.Containers.ListUtils (nubOrd)
import Data.Text qualified as T
import GpgEarendel.Certificate (Certificate (..), Keyring (..), PublicKey (..))
import GpgEarendel.Gpg (importOnto, loadVerifiers, readKeyring)
import GpgEarendel.Issue.Error (IssueError (..))
import GpgEarendel.Json (encodeKeyring, jsonPath)
import GpgEarendel.Offline (Offline, exportPublic)
import GpgEarendel.Status (Status (..), importNovelties, parseStatuses)
import GpgEarendel.Time (Time (..))
import Himari

-- | フィンガープリントを、gpgが出す空白の無い大文字の形に揃える。
normalizeFingerprint :: Text -> Text
normalizeFingerprint = T.toUpper . T.filter (not . isSpace)

-- | 公開鍵のファイルに、主鍵の鍵束には無いものがあれば止まる。
--
-- 主鍵の鍵束の古い写しを繋いだ時に起きる。
-- そのまま主鍵の鍵束から書き出して公開鍵のファイルを上書きすると、
-- 公開鍵のファイルにしか無い副鍵やユーザIDや失効が消えてしまう。
-- 秘密鍵を書き出す時も、公開鍵のファイルでは失効している副鍵を、失効を知らないまま配り直してしまう。
--
-- 何が無いかは種類ごとに数え上げずに、gpgの取り込みに判断させる。
-- 主鍵の鍵束の証明書だけがある鍵束へ公開鍵のファイルを取り込んで、何かが足されたら古いと分かる。
refuseStale
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Offline -> FilePath -> m ()
refuseStale offline published = do
  base <- exportPublic offline
  statuses <- importOnto base published >>= parseStatuses
  case nubOrd (concat [importNovelties reason | Imported reason <- statuses]) of
    [] -> pure ()
    novelties -> throwM (StaleOffline novelties)

-- | `now`の時点で使える副鍵。失効しておらず、期限も切れていないもの。
--
-- 期限の切れた副鍵は、配っても割り当てても使えない。
-- 未配布として発行を止める理由にもならないので、失効した副鍵と同じく無いものとして扱う。
-- `mk-holders.nix`が期限を見ないのは純粋な評価で今の時刻を読めないからで、
-- こちらは実行する時に動くので今の時刻と比べられる。
liveSubkeys :: UTCTime -> Certificate -> [PublicKey]
liveSubkeys now certificate =
  filter (\(k :: PublicKey) -> not k.revoked && not (expired k)) certificate.subkeys
 where
  expired :: PublicKey -> Bool
  expired key = any (\expires -> fromInteger expires.unix <= utcTimeToPOSIXSeconds now) key.expires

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
--
-- `verifiers`は、他の主鍵による証明のような、署名を検証するためだけに使う公開鍵のファイル。
-- 渡さないと、他の主鍵による証明は検証できないものとして書き出される。
-- `json`で生成した時と同じものを渡さないと、生成し直すだけで証明の検証結果が変わってしまう。
regenerateJson
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [FilePath] -> FilePath -> m Certificate
regenerateJson verifiers path = do
  output <- maybe (throwM (PublicKeyIsJson path)) pure (jsonPath path)
  keyring <- loadVerifiers verifiers >>= (`readKeyring` path)
  writeBinaryFileDurableAtomic output (encodeKeyring keyring)
  singleCertificate path keyring
