-- | 公開鍵の配布のテスト。
--
-- 送り先は全て偽のものなので、本物の送り先との噛み合わせはここでは確かめられない。
-- `gh`と`keybase`へ渡す引数の組み立ても、ここでは通らない。
module Spec.PublishSpec (tests) where

import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Text.Encoding qualified as TE
import Fixture (shouldReturn)
import GpgEarendel.Gpg (GpgError (..))
import GpgEarendel.Publish (PublishOptions (..), publishAllWith, publishWith)
import GpgEarendel.Publish.Declaration
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.GitHub (Registered (..), decodeRegistered, publishToGitHub)
import GpgEarendel.Publish.Keybase (publishToKeybase)
import GpgEarendel.Publish.KeysOpenpgpOrg (publishToKeysOpenpgpOrg, unconfirmed)
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import Himari
import PublishFixture
import Test.Sandwich

-- | どこにも繋がらないURL。keys.openpgp.orgへ配らないテストで使う。
unreachable :: String
unreachable = "http://127.0.0.1:1"

toGitHub :: (MonadUnliftIO m) => Publishing -> Bool -> m Outcome
toGitHub publishing dryRun =
  runSimpleNoLogEnv
    (publishToGitHub (fakeGitHubClient publishing.gitHub) dryRun publishing.target)

toKeybase :: (MonadUnliftIO m) => Publishing -> Bool -> m Outcome
toKeybase publishing dryRun =
  runSimpleNoLogEnv
    (publishToKeybase (fakeKeybaseClient publishing.keybase) dryRun publishing.target)

toKeyserver :: (MonadUnliftIO m) => Publishing -> Keyserver -> Bool -> m Outcome
toKeyserver publishing keyserver dryRun =
  runSimpleNoLogEnv (publishToKeysOpenpgpOrg keyserver.url dryRun publishing.target)

-- | `toKeyserver`の、配る公開鍵のファイルを選べるもの。
fileToKeyserver :: (MonadUnliftIO m) => Publishing -> Keyserver -> Bool -> FilePath -> m Outcome
fileToKeyserver publishing keyserver dryRun path =
  runSimpleNoLogEnv
    ( publishToKeysOpenpgpOrg
        keyserver.url
        dryRun
        Target
          { name = publishing.target.name
          , path
          , fingerprint = publishing.target.fingerprint
          , keyId = publishing.target.keyId
          }
    )

-- | 公開鍵のブロックの後ろに秘密鍵のブロックを繋いだファイルを、このテストのディレクトリに書く。
--
-- 先頭だけを見ると公開鍵のファイルに見える。
writeMixed :: (MonadIO m) => Publishing -> m FilePath
writeMixed publishing = do
  let mixed = takeDirectory publishing.newer </> "mixed.asc"
  public <- liftIO (B.readFile publishing.files.newer)
  secret <- liftIO (B.readFile publishing.files.secret)
  writeBinaryFile mixed (public <> secret)
  pure mixed

-- | 偽のGitHubに登録されている鍵の、名前と公開鍵。
registered :: (MonadIO m) => Publishing -> m [(Maybe Text, Maybe Text)]
registered publishing =
  fmap (\(r :: Registered) -> (r.name, r.rawKey)) <$> readIORef publishing.gitHub.keys

-- | 偽のGitHubが、登録した時の公開鍵を返さないようにする。
forgetRawKey :: (MonadIO m) => Publishing -> m ()
forgetRawKey publishing =
  modifyIORef' publishing.gitHub.keys (fmap (\(r :: Registered) -> r{rawKey = Nothing}))

-- | 公開鍵のファイルを、偽のKeybaseに載せておく。
putOnKeybase :: (MonadIO m) => Publishing -> FilePath -> m ()
putOnKeybase publishing file =
  liftIO (B.readFile file) >>= writeIORef publishing.keybase.published . Just

-- | 公開鍵のファイルを、偽のKeybaseが読む鍵束へ入れておく。
putInKeyring :: (MonadIO m) => Publishing -> FilePath -> m ()
putInKeyring publishing file =
  liftIO (B.readFile file) >>= writeIORef publishing.keybase.keyring . Just

-- | 偽のKeybaseに載っている公開鍵。
onKeybase :: (MonadIO m) => Publishing -> m (Maybe Text)
onKeybase publishing = fmap TE.decodeUtf8Lenient <$> readIORef publishing.keybase.published

writeDeclaration :: (MonadIO m) => Publishing -> Value -> m ()
writeDeclaration publishing content =
  writeBinaryFile publishing.declaration (BL.toStrict (encode content))

tests :: TopSpec
tests = introduceWith "配る公開鍵を作る" material (\action -> withMaterial (void . action)) do
  describe "readDeclaration" do
    let reading :: (MonadThrow m, MonadUnliftIO m) => Value -> m (Either Bool Declaration)
        reading content = withSystemTempDirectory "gpg-earendel-declaration-test" \directory -> do
          let path = directory </> "certificates.json"
          writeBinaryFile path (BL.toStrict (encode content))
          over _Left (\case InvalidDeclaration invalid _ -> invalid == path)
            <$> try (readDeclaration path)
    it "証明書ごとの公開鍵のファイルと送り先を読む" do
      reading
        [aesonQQ|{
          "certificates": {
            "a": {
              "publicKey": "a.asc",
              "destinations": ["keys.openpgp.org", "github", "keybase"]
            }
          }
        }|]
        `shouldReturn` Right
          Declaration
            { certificates =
                Map.singleton
                  "a"
                  Declared{publicKey = "a.asc", destinations = [KeysOpenpgpOrg, GitHub, Keybase]}
            }
    it "知らない送り先があれば止まる" do
      reading
        [aesonQQ|{"certificates": {"a": {"publicKey": "a.asc", "destinations": ["gitlab"]}}}|]
        `shouldReturn` Left True
    it "知らないキーがあれば、捨てずに止まる" do
      reading
        [aesonQQ|{
          "certificates": {"a": {"publicKey": "a.asc", "destinations": [], "note": "x"}}
        }|]
        `shouldReturn` Left True
  describe "decodeRegistered" do
    it "GitHubの応答から、使うものだけを読む" do
      decodeRegistered
        ( BL.toStrict
            ( encode
                [aesonQQ|[
                  {
                    "id": 3,
                    "key_id": "3262EFF25BA0D270",
                    "name": "a.asc",
                    "raw_key": "x",
                    "emails": []
                  },
                  {"id": 4, "key_id": "0123456789ABCDEF", "name": null, "raw_key": null}
                ]|]
            )
        )
        `shouldBe` Right
          [ Registered{id = 3, keyId = "3262EFF25BA0D270", name = Just "a.asc", rawKey = Just "x"}
          , Registered{id = 4, keyId = "0123456789ABCDEF", name = Nothing, rawKey = Nothing}
          ]
  describe "publishToGitHub" do
    it "登録されていなければ登録し、もう一度実行しても何も頼まない" do
      withPublishing \publishing -> do
        newer <- readText publishing.newer
        toGitHub publishing False `shouldReturn` Updated
        registered publishing `shouldReturn` [(Just "test-public-key.asc", Just newer)]
        readIORef publishing.gitHub.calls `shouldReturn` ["list", "add test-public-key.asc"]
        toGitHub publishing False `shouldReturn` AlreadyCurrent
        readIORef publishing.gitHub.calls
          `shouldReturn` ["list", "add test-public-key.asc", "list"]
    it "古いものが登録されていれば、消してから登録し直す" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.files.older
        newer <- readText publishing.newer
        toGitHub publishing False `shouldReturn` Updated
        registered publishing `shouldReturn` [(Just "test-public-key.asc", Just newer)]
        readIORef publishing.gitHub.calls
          `shouldReturn` ["list", "remove 1", "add test-public-key.asc"]
    it "--dry-runなら、古いものが登録されていても何も変えない" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.files.older
        older <- readText publishing.files.older
        toGitHub publishing True `shouldReturn` WouldUpdate
        registered publishing `shouldReturn` [(Just "before", Just older)]
        readIORef publishing.gitHub.calls `shouldReturn` ["list"]
    it "登録に失敗したら、消した古いものを登録し直して失敗を伝える" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.files.older
        older <- readText publishing.files.older
        writeIORef publishing.gitHub.refusal RefusingOnce
        result <- try (toGitHub publishing False)
        over _Left (\case GitHubRestored _ -> True; _ -> False) result `shouldBe` Left True
        registered publishing `shouldReturn` [(Just "before", Just older)]
    -- 宣言のファイルで、公開鍵のファイルと秘密鍵を書き出したファイルを取り違えた場合。
    it "秘密鍵の入ったファイルは、GitHubへ何も頼まずに止まる" do
      withPublishing \publishing -> do
        mixed <- writeMixed publishing
        for_ [publishing.files.secret, mixed] \file ->
          for_ [True, False] \dryRun -> do
            result <-
              try
                ( runSimpleNoLogEnv
                    ( publishToGitHub
                        (fakeGitHubClient publishing.gitHub)
                        dryRun
                        Target
                          { name = publishing.target.name
                          , path = file
                          , fingerprint = publishing.target.fingerprint
                          , keyId = publishing.target.keyId
                          }
                    )
                )
            result `shouldBe` Left (SecretKeyIncluded file)
        readIORef publishing.gitHub.calls `shouldReturn` []
        registered publishing `shouldReturn` []
    it "公開鍵のブロックの前に文が付いたファイルでも、登録するのは公開鍵だけにする" do
      withPublishing \publishing -> do
        newer <- readText publishing.newer
        -- 登録する時の名前はファイルの名前から付くので、同じ名前のまま前に文を足す。
        writeBinaryFile
          publishing.newer
          (TE.encodeUtf8 ("a note that must not leave\n\n" <> newer))
        toGitHub publishing False `shouldReturn` Updated
        registered publishing `shouldReturn` [(Just "test-public-key.asc", Just newer)]
    it "登録し直しにも失敗したら、GitHubに公開鍵が無いことを伝える" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.files.older
        writeIORef publishing.gitHub.refusal Refusing
        result <- try (toGitHub publishing False)
        over _Left (\case GitHubLost _ _ -> True; _ -> False) result `shouldBe` Left True
        registered publishing `shouldReturn` []
    it "登録した時の公開鍵が返らなければ、比べずに登録し直す" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.newer
        forgetRawKey publishing
        newer <- readText publishing.newer
        toGitHub publishing True `shouldReturn` WouldUpdate
        toGitHub publishing False `shouldReturn` Updated
        registered publishing `shouldReturn` [(Just "test-public-key.asc", Just newer)]
    it "登録した時の公開鍵が返らないまま登録に失敗したら、戻せないことを伝える" do
      withPublishing \publishing -> do
        registerOnGitHub publishing publishing.files.older
        forgetRawKey publishing
        writeIORef publishing.gitHub.refusal RefusingOnce
        result <- try (toGitHub publishing False)
        over _Left (\case GitHubLost _ _ -> True; _ -> False) result `shouldBe` Left True
        registered publishing `shouldReturn` []
        -- 戻すための登録は試していない。
        readIORef publishing.gitHub.calls
          `shouldReturn` ["list", "remove 1", "add test-public-key.asc"]
  describe "unconfirmed" do
    it "確認すれば引けるようになるアドレスだけを選び、失効したアドレスは選ばない" do
      unconfirmed
        ( Map.fromList
            [ ("pending@example.com", "pending")
            , ("published@example.com", "published")
            , ("revoked@example.com", "revoked")
            , ("unpublished@example.com", "unpublished")
            ]
        )
        `shouldBe` ["pending@example.com", "unpublished@example.com"]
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
        older <- readText publishing.files.older
        newer <- readText publishing.newer
        writeIORef keyserver.stored (Just older)
        toKeyserver publishing keyserver False `shouldReturn` Updated
        readIORef keyserver.stored `shouldReturn` Just newer
    it "サーバが他の鍵による証明を除いて返しても、同じだと分かる" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        -- `certified`は`revoked`に他の鍵による証明を足しただけのものなので、
        -- `revoked`が、keys.openpgp.orgが証明を除いて返すものに当たる。
        served <- readText publishing.files.revoked
        writeIORef keyserver.stored (Just served)
        -- 送らないことを、送れば失敗する状態にして確かめる。
        writeIORef keyserver.refusing True
        fileToKeyserver publishing keyserver False publishing.files.certified
          `shouldReturn` AlreadyCurrent
    -- 他の鍵による証明を数えないようにしても、自分の鍵の変更は見落とさない。
    it "主鍵の期限を延ばしたものは、更新が要ると分かる" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        readText publishing.files.newer >>= writeIORef keyserver.stored . Just
        fileToKeyserver publishing keyserver True publishing.files.extended
          `shouldReturn` WouldUpdate
    it "副鍵を失効させたものは、更新が要ると分かる" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        readText publishing.files.extended >>= writeIORef keyserver.stored . Just
        fileToKeyserver publishing keyserver True publishing.files.revoked
          `shouldReturn` WouldUpdate
        -- 失効させたものが載っていれば、同じだと分かる。
        readText publishing.files.revoked >>= writeIORef keyserver.stored . Just
        fileToKeyserver publishing keyserver True publishing.files.revoked
          `shouldReturn` AlreadyCurrent
    -- 確認の済んだメールアドレスが1つも無いと、keys.openpgp.orgはユーザIDの無い公開鍵を返す。
    it "サーバがユーザIDの無い公開鍵を返したら、載っていないものとして送る" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        newer <- readText publishing.newer
        readText publishing.files.uidless >>= writeIORef keyserver.stored . Just
        toKeyserver publishing keyserver True `shouldReturn` WouldUpdate
        toKeyserver publishing keyserver False `shouldReturn` Updated
        readIORef keyserver.stored `shouldReturn` Just newer
    it "サーバが公開鍵ではないものを返したら、送らずに失敗を伝える" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        writeIORef keyserver.stored (Just "not a key\n")
        for_ [True, False] \dryRun -> do
          result <- try (toKeyserver publishing keyserver dryRun)
          -- どのURLの応答がおかしかったのかが、失敗から分かる。
          over _Left (\case InvalidServerResponse url _ -> url; _ -> "") result
            `shouldBe` Left
              ( keyserver.url
                  <> "/vks/v1/by-fingerprint/"
                  <> convert publishing.target.fingerprint
              )
        readIORef keyserver.stored `shouldReturn` Just "not a key\n"
    it "公開鍵のブロックの前に文が付いたファイルでも、送るのは公開鍵だけにする" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        newer <- readText publishing.newer
        let noted = takeDirectory publishing.newer </> "noted.asc"
        writeBinaryFile noted (TE.encodeUtf8 ("a note that must not leave\n\n" <> newer))
        fileToKeyserver publishing keyserver False noted `shouldReturn` Updated
        readIORef keyserver.stored `shouldReturn` Just newer
    it "秘密鍵の入ったファイルは、送らずに止まる" do
      withPublishing \publishing -> withKeyserver publishing.target.fingerprint \keyserver -> do
        mixed <- writeMixed publishing
        for_ [publishing.files.secret, mixed] \file ->
          for_ [True, False] \dryRun -> do
            result <- try (fileToKeyserver publishing keyserver dryRun file)
            result `shouldBe` Left (SecretKeyIncluded file)
        readIORef keyserver.stored `shouldReturn` Nothing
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
        putOnKeybase publishing publishing.files.older
        putInKeyring publishing publishing.newer
        newer <- readText publishing.newer
        toKeybase publishing False `shouldReturn` Updated
        onKeybase publishing `shouldReturn` Just newer
        -- 送っていないことを、鍵束を空にしても結果が変わらないことで確かめる。
        writeIORef publishing.keybase.keyring Nothing
        toKeybase publishing False `shouldReturn` AlreadyCurrent
    it "鍵束が古ければ、送らずに止まる" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.files.older
        putInKeyring publishing publishing.files.older
        older <- readText publishing.files.older
        for_ [False, True] \dryRun -> do
          result <- try (toKeybase publishing dryRun)
          over _Left (\case KeyringBehind _ -> True; _ -> False) result `shouldBe` Left True
        onKeybase publishing `shouldReturn` Just older
    it "Keybaseに証明書が載っていなければ、載せようとせずに止まる" do
      withPublishing \publishing -> do
        putInKeyring publishing publishing.newer
        for_ [False, True] \dryRun -> do
          result <- try (toKeybase publishing dryRun)
          result `shouldBe` Left NotOnKeybase
        onKeybase publishing `shouldReturn` Nothing
    it "鍵束に証明書が無ければ、送らずに止まる" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.files.older
        result <- try (toKeybase publishing False)
        over _Left (\case KeyringBehind _ -> True; _ -> False) result `shouldBe` Left True
    it "--dry-runなら送らない" do
      withPublishing \publishing -> do
        putOnKeybase publishing publishing.files.older
        putInKeyring publishing publishing.newer
        older <- readText publishing.files.older
        toKeybase publishing True `shouldReturn` WouldUpdate
        onKeybase publishing `shouldReturn` Just older
  describe "publish" do
    it "1つの送り先が失敗しても残りへ配り、最後に失敗を伝える" do
      withPublishing \publishing -> do
        -- Keybaseは鍵束が空なので失敗する。その後ろのGitHubへは配られる。
        putOnKeybase publishing publishing.files.older
        writeDeclaration
          publishing
          [aesonQQ|{
            "certificates": {
              "test": {"publicKey": "test-public-key.asc", "destinations": ["keybase", "github"]}
            }
          }|]
        let options = PublishOptions{dryRun = False, declaration = publishing.declaration}
            services = servicesOf publishing unreachable
        results <- runSimpleNoLogEnv (publishAllWith services options)
        fmap fst results `shouldBe` [("test", Keybase), ("test", GitHub)]
        fmap (\case (_, Failed _) -> True; _ -> False) results `shouldBe` [True, False]
        result <- try (runSimpleNoLogEnv (publishWith services options))
        result `shouldBe` Left (PublishFailed [("test", Keybase)])
        length <$> readIORef publishing.gitHub.keys `shouldReturn` 1
    it "公開鍵のファイルを読めなければ、何も送らずに止まる" do
      withPublishing \publishing -> do
        writeDeclaration
          publishing
          [aesonQQ|{
            "certificates": {
              "test": {"publicKey": "test-public-key.asc", "destinations": ["github"]}
            }
          }|]
        removeFile publishing.newer
        result <-
          tryAny
            ( runSimpleNoLogEnv
                ( publishAllWith
                    (servicesOf publishing unreachable)
                    PublishOptions{dryRun = False, declaration = publishing.declaration}
                )
            )
        isLeft result `shouldBe` True
        readIORef publishing.gitHub.calls `shouldReturn` []
