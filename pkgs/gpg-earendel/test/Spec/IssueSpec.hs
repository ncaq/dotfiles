-- | 副鍵の発行と秘密鍵の書き出しを、実際のgpgで通すテスト。
--
-- 鍵束はテストごとに`OfflineFixture.withScratch`で作る。
-- 状態を書き換える操作なので、テストの間で鍵束を共有しない。
module Spec.IssueSpec (tests) where

import Data.ByteString qualified as B
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Fixture (shouldReturn)
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Export (ExportOptions (..), export)
import GpgEarendel.Holders
import GpgEarendel.Issue (IssueOptions (..), issue)
import GpgEarendel.Issue.Error (IssueError (..))
import GpgEarendel.Offline (OfflineError (..))
import GpgEarendel.Pinentry (PinentryError (..))
import GpgEarendel.Status (Novelty (..))
import GpgEarendel.Subkey
import Himari
import OfflineFixture
import Test.Sandwich

-- | 既定の引数。鍵を作るのに時間のかかるRSAではなくed25519で発行する。
issueOptions :: Scratch -> Text -> IssueOptions
issueOptions scratch holder =
  IssueOptions
    { home = scratch.home
    , holder
    , capabilities = []
    , withEncrypt = False
    , createHolder = False
    , adopt = []
    , algorithm = fromMaybe defaultAlgorithm (parseAlgorithm "ed25519")
    , expiration = defaultExpiration
    , output = Nothing
    , pinentry = Just scratch.pinentry
    , verifiers = []
    , holdersFile = Nothing
    , publicKey = scratch.publicKey
    }

exportOptions :: Scratch -> Text -> FilePath -> ExportOptions
exportOptions scratch holder output =
  ExportOptions
    { home = scratch.home
    , holder
    , output
    , pinentry = Just scratch.pinentry
    , holdersFile = Nothing
    , publicKey = scratch.publicKey
    }

runIssue :: (MonadUnliftIO m) => IssueOptions -> m ()
runIssue = runSimpleNoLogEnv . issue

runExport :: (MonadUnliftIO m) => ExportOptions -> m ()
runExport = runSimpleNoLogEnv . export

-- | holderが持っている鍵のフィンガープリント。
heldBy :: (MonadIO m, MonadThrow m) => Scratch -> Text -> m (Maybe [Text])
heldBy scratch holder = keysOf holder <$> readHolders scratch.holdersFile

-- | 公開鍵のファイルの副鍵の、フィンガープリントと能力。
published :: (MonadThrow m, MonadUnliftIO m) => Scratch -> m [(Text, String)]
published scratch = subkeysOf scratch.publicKey

-- | 書き出した秘密鍵のファイルにある副鍵のフィンガープリント。
secretSubkeys :: (MonadThrow m, MonadUnliftIO m) => Scratch -> FilePath -> m [Text]
secretSubkeys scratch path = do
  records <- offlineGpg scratch.home ["--with-colons", "--show-keys", path] >>= parseRecords
  pure [field 10 r | (p, r) <- zip records (drop 1 records), p.kind == "ssb", r.kind == "fpr"]

-- | 主鍵の鍵束に、`issue`を通さずに副鍵を足す。発行が途中で止まった状態を再現する。
addOrphan :: (MonadThrow m, MonadUnliftIO m) => Scratch -> String -> String -> m Text
addOrphan scratch algorithm usage =
  withAgent scratch (addDirectly scratch.home scratch.primary algorithm usage)

-- | 主鍵の鍵束のagentを起動している間だけ`action`を実行する。
withAgent :: (MonadUnliftIO m) => Scratch -> m a -> m a
withAgent scratch =
  bracket_
    (runProcess_ (proc "gpgconf" ["--homedir", scratch.home, "--launch", "gpg-agent"]))
    (runProcess_ (proc "gpgconf" ["--homedir", scratch.home, "--kill", "gpg-agent"]))

tests :: TopSpec
tests = do
  describe "issue" do
    it "能力ごとに別の副鍵を発行し、holderへ割り当て、秘密鍵を書き出す" do
      withScratch \scratch -> do
        let output = scratch.work </> "secret.asc"
        runIssue
          (issueOptions scratch "new")
            { capabilities = [Sign, Authenticate]
            , createHolder = True
            , output = Just output
            }
        keys <- published scratch
        fmap snd keys `shouldBe` ["e", "s", "a"]
        let issued = fmap fst (drop 1 keys)
        heldBy scratch "new" `shouldReturn` Just issued
        -- 他のholderは変えない。
        heldBy scratch "old" `shouldReturn` Just [scratch.encryption]
        doesFileExist (replaceExtension scratch.publicKey "json") `shouldReturn` True
        secretSubkeys scratch output `shouldReturn` issued
    it "--with-encryptは、まだ誰にも配っていないものも含めて、暗号の副鍵を全て割り当てる" do
      withScratch \scratch -> do
        -- 足したばかりの暗号の副鍵は、どのholderにも載っていない。
        -- `--with-encrypt`が割り当てるものなので、`--adopt`に書かなくても止まらない。
        second <- addOrphan scratch "cv25519" "encr"
        runIssue
          (issueOptions scratch "new")
            { capabilities = [Sign]
            , withEncrypt = True
            , createHolder = True
            }
        keys <- published scratch
        fmap snd keys `shouldBe` ["e", "e", "s"]
        held <- heldBy scratch "new"
        fmap (take 2) held `shouldBe` Just [scratch.encryption, second]
        fmap length held `shouldBe` Just 3
    it "既にholderが持っている鍵は残して、後ろへ足す" do
      withScratch \scratch -> do
        runIssue (issueOptions scratch "old"){capabilities = [Authenticate]}
        keys <- published scratch
        heldBy scratch "old" `shouldReturn` Just (fmap fst keys)
    it "載っていないholderは、--create-holderが無ければ副鍵を足さずに止まる" do
      withScratch \scratch -> do
        result <- try (runIssue (issueOptions scratch "typo"){capabilities = [Sign]})
        result `shouldBe` Left (UnknownHolder "typo")
        withAgent scratch (offlineSubkeyCount scratch) `shouldReturn` 1
    it "同じ能力を2回書かれたら止まる" do
      withScratch \scratch -> do
        result <- try (runIssue (issueOptions scratch "old"){capabilities = [Sign, Sign]})
        result `shouldBe` Left (DuplicatedCapability Sign)
    it "どのholderにも載っていない副鍵があれば、新しく足さずに止まる" do
      withScratch \scratch -> do
        orphan <- addOrphan scratch "ed25519" "sign"
        result <- try (runIssue (issueOptions scratch "old"){capabilities = [Sign]})
        result `shouldBe` Left (Undistributed [orphan])
        withAgent scratch (offlineSubkeyCount scratch) `shouldReturn` 2
    it "期限の切れた副鍵は、どのholderにも載っていなくても止まらず、割り当てもしない" do
      withScratch \scratch -> do
        expiredSign <- withAgent scratch (addExpired scratch.home scratch.primary "ed25519" "sign")
        expiredEncryption <-
          withAgent scratch (addExpired scratch.home scratch.primary "cv25519" "encr")
        runIssue
          (issueOptions scratch "new")
            { capabilities = [Sign]
            , withEncrypt = True
            , createHolder = True
            }
        held <- fromMaybe [] <$> heldBy scratch "new"
        -- 期限の切れていない暗号の副鍵と、発行した署名の副鍵だけを持つ。
        (take 1 held, length held) `shouldBe` ([scratch.encryption], 2)
        filter (`elem` [expiredSign, expiredEncryption]) held `shouldBe` []
    it "期限の切れた副鍵を--adoptに書かれたら止まる" do
      withScratch \scratch -> do
        expired <- withAgent scratch (addExpired scratch.home scratch.primary "ed25519" "sign")
        result <- try (runIssue (issueOptions scratch "old"){adopt = [expired]})
        result `shouldBe` Left (AdoptNotFound [expired])
    it "--adoptは、新しく足さずに既にある副鍵を割り当てる" do
      withScratch \scratch -> do
        orphan <- addOrphan scratch "ed25519" "sign"
        -- 小文字と空白の混ざった書き方も受け付ける。
        runIssue (issueOptions scratch "old"){adopt = [T.toLower (T.intersperse ' ' orphan)]}
        heldBy scratch "old" `shouldReturn` Just [scratch.encryption, orphan]
        fmap fst <$> published scratch `shouldReturn` [scratch.encryption, orphan]
    it "主鍵の鍵束に無い副鍵を--adoptに書かれたら止まる" do
      withScratch \scratch -> do
        let missing = T.replicate 40 "0"
        result <- try (runIssue (issueOptions scratch "old"){adopt = [missing]})
        result `shouldBe` Left (AdoptNotFound [missing])
    it "公開鍵のファイルにある副鍵が主鍵の鍵束に無ければ、上書きせずに止まる" do
      withScratch \scratch -> do
        -- 別の鍵束で足した副鍵が公開鍵のファイルにだけある状態を、
        -- 足して書き出してから主鍵の鍵束で消すことで再現する。
        runIssue (issueOptions scratch "old"){capabilities = [Sign]}
        keys <- published scratch
        withAgent scratch do
          void
            ( offlineGpgWithInput
                scratch.home
                (T.unlines ["key 2", "delkey", "y", "save"])
                ["--command-fd", "0", "--edit-key", convert scratch.primary]
            )
        result <- try (runIssue (issueOptions scratch "old"){capabilities = [Authenticate]})
        -- 副鍵と、それを主鍵に結び付ける署名が、主鍵の鍵束に無い。
        result `shouldBe` Left (StaleOffline [NewSignatures, NewSubkeys])
        published scratch `shouldReturn` keys
    it "公開鍵のファイルにあるユーザIDが主鍵の鍵束に無ければ、上書きせずに止まる" do
      withScratch \scratch -> do
        stale <- makeStale scratch
        original <- liftIO (B.readFile scratch.publicKey)
        result <- try (runIssue (issueOptions stale "old"){capabilities = [Sign]})
        isStale result `shouldBe` True
        liftIO (B.readFile scratch.publicKey) `shouldReturn` original
        withAgent stale (offlineSubkeyCount stale) `shouldReturn` 1
    it "検証のためのファイルを渡すと、別の主鍵による証明を検証できたものとしてJSONに残す" do
      withScratch \scratch -> do
        -- 別の主鍵で主鍵のユーザIDを証明して、その主鍵の公開鍵を別のファイルに置く。
        let certifierFile = scratch.work </> "certifier.asc"
            json = replaceExtension scratch.publicKey "json"
            missing = "\"check\": \"missingKey\""
        withAgent scratch do
          void
            ( offlineGpg
                scratch.home
                ["--quick-gen-key", "Certifier <certifier@example.com>", "ed25519", "cert", "1y"]
            )
          void
            ( offlineGpg
                scratch.home
                ["-u", "certifier@example.com", "--quick-sign-key", convert scratch.primary]
            )
          certifier <- offlineGpg scratch.home ["--armor", "--export", "certifier@example.com"]
          writeBinaryFile certifierFile (TE.encodeUtf8 certifier)
          exported <- offlineGpg scratch.home ["--armor", "--export", convert scratch.primary]
          writeBinaryFile scratch.publicKey (TE.encodeUtf8 exported)
        runIssue (issueOptions scratch "old"){capabilities = [Sign]}
        (T.isInfixOf missing . TE.decodeUtf8Lenient <$> liftIO (B.readFile json))
          `shouldReturn` True
        runIssue
          (issueOptions scratch "old"){capabilities = [Authenticate], verifiers = [certifierFile]}
        (T.isInfixOf missing . TE.decodeUtf8Lenient <$> liftIO (B.readFile json))
          `shouldReturn` False
    it "パスフレーズを続けて誤ると、副鍵を足さずに止まる" do
      withScratch \scratch -> do
        result <-
          try
            ( runIssue
                (issueOptions scratch "old")
                  { capabilities = [Sign]
                  , pinentry = Just scratch.wrongPinentry
                  }
            )
        result `shouldBe` Left BadPassphrase
        withAgent scratch (offlineSubkeyCount scratch) `shouldReturn` 1
    it "パスフレーズの入力を取り消すと止まる" do
      withScratch \scratch -> do
        result <-
          try
            ( runIssue
                (issueOptions scratch "old")
                  { capabilities = [Sign]
                  , pinentry = Just scratch.cancellingPinentry
                  }
            )
        result `shouldBe` Left InputCancelled
  describe "export" do
    it "holderが持っている副鍵だけを書き出し、既にあるファイルは上書きしない" do
      withScratch \scratch -> do
        runIssue
          (issueOptions scratch "new"){capabilities = [Sign], createHolder = True}
        let output = scratch.work </> "old.asc"
        runExport (exportOptions scratch "old" output)
        secretSubkeys scratch output `shouldReturn` [scratch.encryption]
        result <- try (runExport (exportOptions scratch "new" output))
        result `shouldBe` Left (OutputExists output)
        secretSubkeys scratch output `shouldReturn` [scratch.encryption]
    it "載っていないholderは止まる" do
      withScratch \scratch -> do
        result <- try (runExport (exportOptions scratch "typo" (scratch.work </> "typo.asc")))
        result `shouldBe` Left (UnknownHolder "typo")
    it "書き出す先のディレクトリが無いか書き込めなければ、副鍵を足す前に止まる" do
      withScratch \scratch -> do
        let missing = scratch.work </> "missing"
            readOnly = scratch.work </> "read-only"
        createDirectory readOnly
        permissions <- getPermissions readOnly
        setPermissions readOnly (setOwnerWritable False permissions)
        for_ [missing, readOnly] \directory -> do
          let output = directory </> "secret.asc"
          issued <-
            try
              ( runIssue
                  (issueOptions scratch "old"){capabilities = [Sign], output = Just output}
              )
          issued `shouldBe` Left (OutputDirectoryNotWritable directory)
          exported <- try (runExport (exportOptions scratch "old" output))
          exported `shouldBe` Left (OutputDirectoryNotWritable directory)
        withAgent scratch (offlineSubkeyCount scratch) `shouldReturn` 1
    it "holderに載っていても、期限の切れた副鍵は書き出さない" do
      withScratch \scratch -> do
        expired <- withAgent scratch (addExpired scratch.home scratch.primary "ed25519" "sign")
        -- 期限が切れる前に割り当てた副鍵が、`holders.json`に残っている状態を作る。
        -- 公開鍵のファイルも、足した副鍵のある状態に進めておく。
        exported <-
          withAgent
            scratch
            (offlineGpg scratch.home ["--armor", "--export", convert scratch.primary])
        writeBinaryFile scratch.publicKey (TE.encodeUtf8 exported)
        holders <- readHolders scratch.holdersFile
        writeBinaryFile
          scratch.holdersFile
          (encodeHolders (setKeys "old" [scratch.encryption, expired] holders))
        let output = scratch.work </> "old.asc"
        runExport (exportOptions scratch "old" output)
        secretSubkeys scratch output `shouldReturn` [scratch.encryption]
    it "公開鍵のファイルにあるものが主鍵の鍵束に無ければ、書き出さずに止まる" do
      -- 公開鍵のファイルでは失効した副鍵を、失効を知らない古い鍵束から配り直さないためである。
      withScratch \scratch -> do
        stale <- makeStale scratch
        let output = scratch.work </> "stale.asc"
        result <- try (runExport (exportOptions stale "old" output))
        isStale result `shouldBe` True
        doesFileExist output `shouldReturn` False
 where
  -- 主鍵の鍵束が公開鍵のファイルより古いことを理由に止まったか。
  isStale :: Either IssueError () -> Bool
  isStale = \case
    Left (StaleOffline _) -> True
    _ -> False
  -- 主鍵の鍵束にある副鍵の数。
  offlineSubkeyCount :: (MonadThrow m, MonadUnliftIO m) => Scratch -> m Int
  offlineSubkeyCount scratch = do
    records <- offlineGpg scratch.home ["--with-colons", "--list-keys"] >>= parseRecords
    pure (length [r | r <- records, r.kind == "sub"])
