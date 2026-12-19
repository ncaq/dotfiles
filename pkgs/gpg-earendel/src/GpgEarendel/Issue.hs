-- | 副鍵の発行と、holderへ配る秘密鍵の書き出し。
--
-- 主鍵の鍵束で副鍵を足し、公開鍵のファイルとそのJSONと`holders.json`へ書き残す。
-- どのholderに何を配るかは`holders.json`が決め、秘密鍵の書き出しはそれに従う。
--
-- # 途中で止まった時
--
-- 副鍵を足す操作は冪等ではなく、やり直すと副鍵がもう1つ増える。
-- そこで副鍵を1つ足すたびに、秘密鍵の書き出しより先に書き残す。
-- 足してから書き残すまでの間に止まると、どのholderにも載っていない副鍵が主鍵の鍵束に残る。
-- 次に発行する時にそれを見つけたら、新しく足さずに止まり、
-- `adopt`でholderへ割り当てるか、失効させるかを人に決めさせる。
module GpgEarendel.Issue
  ( Capability (..)
  , IssueOptions (..)
  , ExportOptions (..)
  , IssueError (..)
  , issue
  , export
  , staleSubkeys
  , normalizeFingerprint
  ) where

import Data.Char (isSpace)
import Data.Containers.ListUtils (nubOrd)
import Data.List qualified as L
import Data.Set qualified as Set
import Data.Text qualified as T
import GpgEarendel.Certificate
  ( Capabilities (..)
  , Certificate (..)
  , Keyring (..)
  , PublicKey (..)
  )
import GpgEarendel.Gpg (loadVerifiers, readKeyring)
import GpgEarendel.Holders
  ( encodeHolders
  , heldFingerprints
  , holdersPath
  , keysOf
  , readHolders
  , setKeys
  )
import GpgEarendel.Json (encodeKeyring, jsonPath)
import GpgEarendel.Offline
  ( Offline
  , OfflineError (..)
  , addSubkey
  , exportPublic
  , exportSecretSubkeys
  , withOffline
  )
import GpgEarendel.Pinentry (defaultPrograms)
import Himari

-- | 発行する副鍵に持たせる能力。
--
-- 1つの副鍵には1つの能力だけを持たせる。
-- 署名の鍵だけ、認証の鍵だけを配れるようにするためである。
-- 暗号の副鍵は送る側が宛先を選べるように全てのholderで共通にするので、ここでは発行しない。
data Capability
  = Sign
  | Authenticate
  deriving stock (Bounded, Enum, Eq, Ord, Show)

-- | `gpg --quick-add-key`に渡す用途の名前。
usageOf :: Capability -> String
usageOf = \case
  Sign -> "sign"
  Authenticate -> "auth"

data IssueOptions = IssueOptions
  { home :: FilePath
  -- ^ 主鍵の秘密鍵を置いている鍵束のディレクトリ。
  , holder :: Text
  , capabilities :: [Capability]
  -- ^ 新しく発行する副鍵の能力。1つにつき副鍵を1つ発行する。
  , withEncrypt :: Bool
  -- ^ 失効していない暗号の副鍵を全てholderへ割り当てる。
  , createHolder :: Bool
  -- ^ `holders.json`に載っていないholderを足す。
  , adopt :: [Text]
  -- ^ 新しく発行せずにholderへ割り当てる、主鍵の鍵束に既にある副鍵のフィンガープリント。
  , algorithm :: String
  , expire :: String
  , output :: Maybe FilePath
  -- ^ holderの秘密鍵を書き出すファイル。
  , pinentry :: Maybe FilePath
  , holdersFile :: Maybe FilePath
  -- ^ `holders.json`のパス。無ければ公開鍵のファイルと同じディレクトリのものを使う。
  , publicKey :: FilePath
  -- ^ `key/ncaq-public-key.asc`のような公開鍵のファイル。
  }
  deriving stock (Eq, Show)

data ExportOptions = ExportOptions
  { home :: FilePath
  , holder :: Text
  , output :: FilePath
  , pinentry :: Maybe FilePath
  , holdersFile :: Maybe FilePath
  , publicKey :: FilePath
  }
  deriving stock (Eq, Show)

data IssueError
  = -- | 発行も割り当ても頼まれていない。
    NothingToIssue
  | -- | 同じ能力が2回書かれている。
    DuplicatedCapability Capability
  | -- | 公開鍵のファイルの証明書が1つではない。
    NotSingleCertificate FilePath Int
  | -- | 公開鍵のファイルが既にJSONである。
    PublicKeyIsJson FilePath
  | -- | holderが`holders.json`に載っていない。
    UnknownHolder Text
  | -- | 公開鍵のファイルにある副鍵の状態が、主鍵の鍵束より新しい。
    StaleOffline [Text]
  | -- | 主鍵の鍵束に、どのholderにも載っていない副鍵がある。
    Undistributed [Text]
  | -- | 割り当てるように頼まれた鍵が、主鍵の鍵束の失効していない副鍵に無い。
    AdoptNotFound [Text]
  | -- | 失効していない暗号の副鍵が無い。
    NoEncryptionSubkey
  | -- | holderが、主鍵の鍵束から書き出せる副鍵を持っていない。
    NothingToExport Text
  deriving stock (Eq, Show)

instance Exception IssueError where
  displayException = \case
    NothingToIssue ->
      "することがありません。--capabilityか--with-encryptか--adoptを指定してください"
    DuplicatedCapability capability ->
      "同じ能力の副鍵を一度に2つは発行しません: " <> usageOf capability
    NotSingleCertificate path count ->
      path <> "の証明書が1つではありません: " <> show count <> "個"
    PublicKeyIsJson path -> path <> "はJSONです。公開鍵のファイルを指定してください"
    UnknownHolder holder ->
      convert holder
        <> "はholders.jsonに載っていません。新しく足すなら--create-holderを付けてください"
    StaleOffline fingerprints ->
      "公開鍵のファイルにある副鍵の状態が、主鍵の鍵束にありません。"
        <> "このまま書き出すと公開鍵のファイルが古い状態に戻ります: "
        <> unwords (fmap convert fingerprints)
    Undistributed fingerprints ->
      "主鍵の鍵束に、どのholderにも載っていない副鍵があります。"
        <> "前の発行が途中で止まったのかもしれません。"
        <> "--adoptでholderへ割り当てるか、失効させてください: "
        <> unwords (fmap convert fingerprints)
    AdoptNotFound fingerprints ->
      "主鍵の鍵束の失効していない副鍵にありません: " <> unwords (fmap convert fingerprints)
    NoEncryptionSubkey -> "失効していない暗号の副鍵がありません"
    NothingToExport holder ->
      convert holder <> "は、主鍵の鍵束から書き出せる副鍵を持っていません"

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

-- | 副鍵を発行してholderへ割り当て、公開鍵のファイルとそのJSONと`holders.json`を書き換える。
issue :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => IssueOptions -> m ()
issue options = do
  let adopt = nubOrd (fmap normalizeFingerprint options.adopt)
  when (null options.capabilities && not options.withEncrypt && null adopt) do
    throwM NothingToIssue
  for_ (L.group (L.sort options.capabilities)) \case
    capability : _ : _ -> throwM (DuplicatedCapability capability)
    _ -> pure ()
  -- 副鍵を足してから書き残せないと分かるのでは遅いので、先に確かめる。
  when (isNothing (jsonPath options.publicKey)) (throwM (PublicKeyIsJson options.publicKey))
  traverse_ refuseExisting options.output
  let holdersFile = fromMaybe (holdersPath options.publicKey) options.holdersFile
  published <- readSingleCertificate options.publicKey
  holders <- readHolders holdersFile
  existing <- case keysOf options.holder holders of
    Just keys -> pure keys
    Nothing
      | options.createHolder -> pure []
      | otherwise -> throwM (UnknownHolder options.holder)
  pinentry <- maybe defaultPrograms (pure . pure) options.pinentry
  withOffline options.home pinentry published.primaryKey.fingerprint \offline -> do
    before <- readOfflineCertificate offline
    case staleSubkeys published before of
      [] -> pure ()
      stale -> throwM (StaleOffline stale)
    let live = liveSubkeys before
        held = heldFingerprints holders
    case adopt L.\\ fingerprintsOf live of
      [] -> pure ()
      missing -> throwM (AdoptNotFound missing)
    case filter (`Set.notMember` held) (fingerprintsOf live) L.\\ adopt of
      [] -> pure ()
      undistributed -> throwM (Undistributed undistributed)
    encryption <-
      if options.withEncrypt
        then case fingerprintsOf (filter (\(k :: PublicKey) -> k.capabilities.encrypt) live) of
          [] -> throwM NoEncryptionSubkey
          keys -> pure keys
        else pure []
    -- 公開鍵のファイルとそのJSONと`holders.json`へ、主鍵の鍵束の今の状態を書き残す。
    let record keys = do
          exportPublic offline >>= writeBinaryFile options.publicKey
          certificate <- regenerateJson options.publicKey
          writeBinaryFile holdersFile (encodeHolders (setKeys options.holder keys holders))
          pure certificate
    let assigned = nubOrd (existing <> encryption <> adopt)
    afterAssign <- record assigned
    (keys, certificate) <-
      foldM
        ( \(keys, _) capability -> do
            created <- addSubkey offline options.algorithm (usageOf capability) options.expire
            let keys' = keys <> [created]
            certificate <- record keys'
            logInfoN (convert (usageOf capability) <> "の副鍵を発行しました: " <> created)
            pure (keys', certificate)
        )
        (assigned, afterAssign)
        options.capabilities
    logInfoN (convert options.publicKey <> "とそのJSONと" <> convert holdersFile <> "を書き換えました")
    for_ options.output \output -> exportHeld offline options.holder output keys certificate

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
    certificate <- readOfflineCertificate offline
    exportHeld offline options.holder options.output keys certificate

-- | 秘密鍵を書き出す先が既にあれば止まる。
--
-- 書き出す直前にも`exportSecretSubkeys`が確かめるが、
-- パスフレーズを聞いたり副鍵を足したりする前に気付けるように、最初にも確かめる。
refuseExisting :: (MonadIO m, MonadThrow m) => FilePath -> m ()
refuseExisting output = do
  exists <- doesPathExist output
  when exists (throwM (OutputExists output))

-- | `keys`のうち、主鍵の鍵束の失効していない副鍵であるものの秘密鍵を書き出す。
--
-- holderは他の証明書の鍵や主鍵も持ち得るが、それらはこの鍵束から副鍵として書き出せないので除く。
-- 失効した副鍵も、配っても使えないので除く。
exportHeld
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Offline
  -> Text
  -> FilePath
  -> [Text]
  -> Certificate
  -> m ()
exportHeld offline holder output keys certificate = do
  let live = fingerprintsOf (liveSubkeys certificate)
      (targets, skipped) = L.partition (`elem` live) keys
  for_ skipped \key ->
    logWarnN (key <> "は主鍵の鍵束の失効していない副鍵ではないので書き出しません")
  when (null targets) (throwM (NothingToExport holder))
  exportSecretSubkeys offline output targets
  logInfoN (convert output <> "へ" <> holder <> "の秘密鍵を書き出しました: " <> T.unwords targets)
  logInfoN "書き出した秘密鍵は主鍵と同じパスフレーズで保護されています"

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
  writeBinaryFile output (encodeKeyring keyring)
  singleCertificate path keyring
