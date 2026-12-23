-- | 副鍵の発行。
--
-- 主鍵の鍵束で副鍵を足し、公開鍵のファイルとそのJSONと`holders.json`へ書き残す。
module GpgEarendel.Issue
  ( IssueOptions (..)
  , issue
  ) where

import Data.Containers.ListUtils (nubOrd)
import Data.List qualified as L
import Data.Set qualified as Set
import GpgEarendel.Certificate (Capabilities (..), Certificate (..), PublicKey (..))
import GpgEarendel.Export (checkOutput, exportHeld)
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
  , holder :: Text
  , capabilities :: [Capability]
  , withEncrypt :: Bool
  , createHolder :: Bool
  , adopt :: [Text]
  , algorithm :: Algorithm
  , expiration :: Expiration
  , output :: Maybe FilePath
  , pinentry :: Maybe FilePath
  , verifiers :: [FilePath]
  , holdersFile :: Maybe FilePath
  , publicKey :: FilePath
  }
  deriving stock (Eq, Show)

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
  traverse_ checkOutput options.output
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
    -- 前の発行が副鍵を足してから書き残すまでの間に止まると、
    -- どのholderにも載っていない副鍵が主鍵の鍵束に残る。
    -- それを見つけたら新しく足さずに止まり、
    -- `adopt`でholderへ割り当てるか、失効させるかを人に決めさせる。
    -- これから割り当てる副鍵は、まだ誰にも載っていなくても未配布とは見なさない。
    -- 足したばかりの暗号の副鍵も、`withEncrypt`だけで配れるようにするためである。
    case filter (`Set.notMember` held) (fingerprintsOf live) L.\\ (adopt <> encryption) of
      [] -> pure ()
      undistributed -> throwM (Undistributed undistributed)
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
    -- `addSubkey`は冪等ではなく、やり直すと副鍵がもう1つ増えるので、
    -- 副鍵を1つ足すたびに、秘密鍵の書き出しより先に書き残す。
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
