-- | 公開鍵の配布のテスト。
--
-- 送り先は全て偽のものなので、本物の送り先との噛み合わせはここでは確かめられない。
module Spec.PublishSpec (tests) where

import Data.Map.Strict qualified as Map
import Data.Text.Encoding qualified as TE
import Fixture (shouldReturn)
import GpgEarendel.Publish (PublishOptions (..), publish, publishAll)
import GpgEarendel.Publish.Declaration
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.GitHub (Registered (..), publishToGitHub)
import GpgEarendel.Publish.Keybase (publishToKeybase)
import GpgEarendel.Publish.KeysOpenpgpOrg (publishToKeysOpenpgpOrg)
import GpgEarendel.Publish.Type (Outcome (..), Services (..), Target (..))
import Himari
import PublishFixture
import Test.Sandwich

toGitHub :: (MonadUnliftIO m) => Publishing -> Bool -> m Outcome
toGitHub publishing dryRun =
  runSimpleNoLogEnv (publishToGitHub publishing.services.gh dryRun publishing.target)

toKeybase :: (MonadUnliftIO m) => Publishing -> Bool -> m Outcome
toKeybase publishing dryRun =
  runSimpleNoLogEnv
    ( publishToKeybase
        publishing.services.keybase
        publishing.services.keyringHome
        dryRun
        publishing.target
    )

toKeyserver :: (MonadUnliftIO m) => Publishing -> Keyserver -> Bool -> m Outcome
toKeyserver publishing keyserver dryRun =
  runSimpleNoLogEnv (publishToKeysOpenpgpOrg keyserver.url dryRun publishing.target)

-- | 偽のGitHubに登録されている鍵の、名前と公開鍵。
registered :: (MonadIO m, MonadThrow m) => Publishing -> m [(Maybe Text, Maybe Text)]
registered publishing = fmap (\(r :: Registered) -> (r.name, r.rawKey)) <$> githubKeys publishing

-- | 1つの証明書だけを書いた`certificates.json`の中身。`fields`は証明書の宣言の中身。
declaring :: Text -> Text -> ByteString
declaring name fields =
  TE.encodeUtf8 ("{ \"certificates\": { \"" <> name <> "\": { " <> fields <> " } } }")

writeDeclaration :: (MonadIO m) => Publishing -> Text -> m ()
writeDeclaration publishing destinations =
  writeBinaryFile
    publishing.declaration
    ( declaring
        "test"
        ("\"publicKey\": \"test-public-key.asc\", \"destinations\": " <> destinations)
    )

tests :: TopSpec
tests = do
  describe "readDeclaration" do
    let reading fields = withSystemTempDirectory "gpg-earendel-declaration-test" \directory -> do
          let path = directory </> "certificates.json"
          writeBinaryFile path (declaring "a" ("\"publicKey\": \"a.asc\", " <> fields))
          over _Left (\case InvalidDeclaration invalid _ -> invalid == path)
            <$> try (readDeclaration path)
    it "証明書ごとの公開鍵のファイルと送り先を読む" do
      reading "\"destinations\": [\"keys.openpgp.org\", \"github\", \"keybase\"]"
        `shouldReturn` Right
          Declaration
            { certificates =
                Map.singleton
                  "a"
                  Declared{publicKey = "a.asc", destinations = [KeysOpenpgpOrg, GitHub, Keybase]}
            }
    it "知らない送り先があれば止まる" do
      reading "\"destinations\": [\"gitlab\"]" `shouldReturn` Left True
    it "知らないキーがあれば、捨てずに止まる" do
      reading "\"destinations\": [], \"note\": \"x\"" `shouldReturn` Left True
  describe "publishToGitHub" do
    it "登録されていなければ登録し、もう一度実行しても何も頼まない" do
      withPublishing \publishing -> do
        newer <- readText publishing.newer
        toGitHub publishing False `shouldReturn` Updated
        registered publishing `shouldReturn` [(Just "test-public-key.asc", Just newer)]
        githubCalls publishing
          `shouldReturn` ["GET user/gpg_keys?per_page=100", "POST user/gpg_keys"]
        toGitHub publishing False `shouldReturn` AlreadyCurrent
        githubCalls publishing
          `shouldReturn` [ "GET user/gpg_keys?per_page=100"
                         , "POST user/gpg_keys"
                         , "GET user/gpg_keys?per_page=100"
                         ]
    it "古いものが登録されていれば、消してから登録し直す" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.older
        newer <- readText publishing.newer
        toGitHub publishing False `shouldReturn` Updated
        registered publishing `shouldReturn` [(Just "test-public-key.asc", Just newer)]
        githubCalls publishing
          `shouldReturn` [ "GET user/gpg_keys?per_page=100"
                         , "DELETE user/gpg_keys/1"
                         , "POST user/gpg_keys"
                         ]
    it "--dry-runなら、古いものが登録されていても何も変えない" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.older
        older <- readText publishing.older
        toGitHub publishing True `shouldReturn` WouldUpdate
        registered publishing `shouldReturn` [(Just "before", Just older)]
        githubCalls publishing `shouldReturn` ["GET user/gpg_keys?per_page=100"]
    it "登録に失敗したら、消した古いものを登録し直して失敗を伝える" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.older
        older <- readText publishing.older
        writeBinaryFile (publishing.state </> "refuse-once") ""
        result <- try (toGitHub publishing False)
        over _Left (\case GitHubRestored _ -> True; _ -> False) result `shouldBe` Left True
        registered publishing `shouldReturn` [(Just "before", Just older)]
    it "登録し直しにも失敗したら、GitHubに公開鍵が無いことを伝える" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.older
        writeBinaryFile (publishing.state </> "refuse") ""
        result <- try (toGitHub publishing False)
        over _Left (\case GitHubLost _ _ -> True; _ -> False) result `shouldBe` Left True
        registered publishing `shouldReturn` []
  describe "publishToKeysOpenpgpOrg" do
    it "載っていなければ送り、もう一度実行しても送らない" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        newer <- readText publishing.newer
        toKeyserver publishing keyserver False `shouldReturn` Updated
        readIORef keyserver.stored `shouldReturn` Just newer
        -- 送らないことを、送れば失敗する状態にして確かめる。
        writeIORef keyserver.refusing True
        toKeyserver publishing keyserver False `shouldReturn` AlreadyCurrent
    it "古いものが載っていれば送る" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        older <- readText publishing.older
        newer <- readText publishing.newer
        writeIORef keyserver.stored (Just older)
        toKeyserver publishing keyserver False `shouldReturn` Updated
        readIORef keyserver.stored `shouldReturn` Just newer
    it "--dry-runなら送らない" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        toKeyserver publishing keyserver True `shouldReturn` WouldUpdate
        readIORef keyserver.stored `shouldReturn` Nothing
    it "サーバが断ったら失敗を伝える" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        writeIORef keyserver.refusing True
        result <- try (toKeyserver publishing keyserver False)
        over _Left (\case ServerRefused _ code _ -> code; _ -> 0) result `shouldBe` Left 503
    it "サーバが別の主鍵を受け取ったと答えたら失敗を伝える" do
      withPublishing \publishing -> withKeyserver "0000" \keyserver -> do
        result <- try (toKeyserver publishing keyserver False)
        -- このサーバは別のフィンガープリントにしか応えないので、取得は404になり、送信の答えが食い違う。
        result `shouldBe` Left (FingerprintMismatch publishing.target.fingerprint "0000")
  describe "publishToKeybase" do
    it "鍵束が公開鍵のファイルと同じなら送り、もう一度実行しても送らない" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.older
        importToKeyring publishing publishing.newer
        toKeybase publishing False `shouldReturn` Updated
        toKeybase publishing False `shouldReturn` AlreadyCurrent
        -- 送っていないことを、鍵束を消しても結果が変わらないことで確かめる。
        runSimpleNoLogEnv
          ( publishToKeybase
              publishing.services.keybase
              (Just "/nonexistent")
              False
              publishing.target
          )
          `shouldReturn` AlreadyCurrent
    it "鍵束が古ければ、送らずに止まる" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.older
        importToKeyring publishing publishing.older
        older <- readText publishing.older
        for_ [False, True] \dryRun -> do
          result <- try (toKeybase publishing dryRun)
          over _Left (\case KeyringBehind _ -> True; _ -> False) result `shouldBe` Left True
        readText (onKeybase publishing) `shouldReturn` older
    it "鍵束に証明書が無ければ、送らずに止まる" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.older
        result <- try (toKeybase publishing False)
        over _Left (\case KeyringBehind _ -> True; _ -> False) result `shouldBe` Left True
    it "--dry-runなら送らない" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.older
        importToKeyring publishing publishing.newer
        older <- readText publishing.older
        toKeybase publishing True `shouldReturn` WouldUpdate
        readText (onKeybase publishing) `shouldReturn` older
  describe "publish" do
    it "1つの送り先が失敗しても残りへ配り、最後に失敗を伝える" do
      withPublishing \publishing -> do
        -- Keybaseは鍵束が空なので失敗する。その後ろのGitHubへは配られる。
        putOnKeybase publishing publishing.older
        writeDeclaration publishing "[\"keybase\", \"github\"]"
        let options =
              PublishOptions
                { dryRun = False
                , services = publishing.services
                , declaration = publishing.declaration
                }
        results <- runSimpleNoLogEnv (publishAll options)
        fmap fst results `shouldBe` [("test", Keybase), ("test", GitHub)]
        fmap (\case (_, Failed _) -> True; _ -> False) results `shouldBe` [True, False]
        result <- try (runSimpleNoLogEnv (publish options))
        result `shouldBe` Left (PublishFailed [("test", Keybase)])
        length <$> githubKeys publishing `shouldReturn` 1
    it "公開鍵のファイルを読めなければ、何も送らずに止まる" do
      withPublishing \publishing -> do
        writeDeclaration publishing "[\"github\"]"
        removeFile publishing.newer
        result <-
          tryAny
            ( runSimpleNoLogEnv
                ( publishAll
                    PublishOptions
                      { dryRun = False
                      , services = publishing.services
                      , declaration = publishing.declaration
                      }
                )
            )
        isLeft result `shouldBe` True
        githubCalls publishing `shouldReturn` []
