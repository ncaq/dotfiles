-- | 副鍵の発行。
--
-- 主鍵の鍵束で副鍵を足し、公開鍵のファイルとそのJSONと`holders.json`へ書き残す。
--
-- # 途中で止まった時
--
-- 副鍵を足す操作は冪等ではなく、やり直すと副鍵がもう1つ増える。
-- そこで副鍵を1つ足すたびに、秘密鍵の書き出しより先に書き残す。
-- 足してから書き残すまでの間に止まると、どのholderにも載っていない副鍵が主鍵の鍵束に残る。
-- 次に発行する時にそれを見つけたら、新しく足さずに止まり、
-- `adopt`でholderへ割り当てるか、失効させるかを人に決めさせる。
--
-- - `GpgEarendel.Issue.Record`: 公開鍵のファイルと主鍵の鍵束にある証明書の、読み取りと突き合わせ
-- - `GpgEarendel.Issue.Error`: 失敗
-- - `GpgEarendel.Export`: 秘密鍵の書き出し
module GpgEarendel.Issue
  ( IssueOptions (..)
  , issue
  ) where

import Data.Containers.ListUtils (nubOrd)
import Data.List qualified as L
import Data.Set qualified as Set
import GpgEarendel.Certificate (Capabilities (..), Certificate (..), PublicKey (..))
import GpgEarendel.Export (exportHeld, refuseExisting)
import GpgEarendel.Holders
  ( encodeHolders
  , heldFingerprints
  , holdersPath
  , keysOf
  , readHolders
  , setKeys
  )
import GpgEarendel.Issue.Error (IssueError (..))
import GpgEarendel.Issue.Record
  ( fingerprintsOf
  , liveSubkeys
  , normalizeFingerprint
  , readOfflineCertificate
  , readSingleCertificate
  , refuseStale
  , regenerateJson
  )
import GpgEarendel.Json (jsonPath)
import GpgEarendel.Offline (addSubkey, exportPublic, withOffline)
import GpgEarendel.Pinentry (defaultPrograms)
import GpgEarendel.Subkey (Algorithm, Capability, Expiration, usageArgument)
import Himari

data IssueOptions = IssueOptions
  { home :: FilePath
  -- ^ 主鍵の秘密鍵を置いている鍵束のディレクトリ。
  , holder :: Text
  , capabilities :: [Capability]
  -- ^ 新しく発行する副鍵の能力。1つにつき副鍵を1つ発行する。
  , withEncrypt :: Bool
  -- ^ 失効も期限切れもしていない暗号の副鍵を全てholderへ割り当てる。
  , createHolder :: Bool
  -- ^ `holders.json`に載っていないholderを足す。
  , adopt :: [Text]
  -- ^ 新しく発行せずにholderへ割り当てる、主鍵の鍵束に既にある副鍵のフィンガープリント。
  , algorithm :: Algorithm
  , expiration :: Expiration
  , output :: Maybe FilePath
  -- ^ holderの秘密鍵を書き出すファイル。
  , pinentry :: Maybe FilePath
  , verifiers :: [FilePath]
  -- ^ JSONを生成し直す時に、署名を検証するためだけに使う公開鍵のファイル。
  , holdersFile :: Maybe FilePath
  -- ^ `holders.json`のパス。無ければ公開鍵のファイルと同じディレクトリのものを使う。
  , publicKey :: FilePath
  -- ^ `key/ncaq-public-key.asc`のような公開鍵のファイル。
  }
  deriving stock (Eq, Show)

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
    refuseStale offline options.publicKey
    before <- readOfflineCertificate offline
    now <- liftIO getCurrentTime
    let live = liveSubkeys now before
        held = heldFingerprints holders
    case adopt L.\\ fingerprintsOf live of
      [] -> pure ()
      missing -> throwM (AdoptNotFound missing)
    encryption <-
      if options.withEncrypt
        then case fingerprintsOf (filter (\(k :: PublicKey) -> k.capabilities.encrypt) live) of
          [] -> throwM NoEncryptionSubkey
          keys -> pure keys
        else pure []
    -- これから割り当てる副鍵は、まだ誰にも載っていなくても未配布とは見なさない。
    -- 足したばかりの暗号の副鍵も、`withEncrypt`だけで配れるようにするためである。
    case filter (`Set.notMember` held) (fingerprintsOf live) L.\\ (adopt <> encryption) of
      [] -> pure ()
      undistributed -> throwM (Undistributed undistributed)
    -- 公開鍵のファイルとそのJSONと`holders.json`へ、主鍵の鍵束の今の状態を書き残す。
    -- 書いている途中で止まっても空や書きかけのファイルが残らないように、
    -- 別のファイルへ書いてから置き換える。
    -- 書きかけのファイルが残ると、次に読み込む時点で失敗して、`adopt`でのやり直しもできなくなる。
    let record keys = do
          exportPublic offline >>= writeBinaryFileDurableAtomic options.publicKey
          certificate <- regenerateJson options.verifiers options.publicKey
          writeBinaryFileDurableAtomic
            holdersFile
            (encodeHolders (setKeys options.holder keys holders))
          pure certificate
    let assigned = nubOrd (existing <> encryption <> adopt)
    afterAssign <- record assigned
    (keys, certificate) <-
      foldM
        ( \(keys, _) capability -> do
            created <- addSubkey offline options.algorithm capability options.expiration
            let keys' = keys <> [created]
            certificate <- record keys'
            logInfoN (convert (usageArgument capability) <> "の副鍵を発行しました: " <> created)
            pure (keys', certificate)
        )
        (assigned, afterAssign)
        options.capabilities
    logInfoN (convert options.publicKey <> "とそのJSONと" <> convert holdersFile <> "を書き換えました")
    for_ options.output \output ->
      exportHeld offline options.holder output keys (liveSubkeys now certificate)
