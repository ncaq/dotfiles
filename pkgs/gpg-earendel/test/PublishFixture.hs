-- | 公開鍵の配布のテストのための、使い捨ての公開鍵と偽の送り先。
--
-- 本物の送り先へは繋がない。
-- GitHubとKeybaseは状態を`IORef`に持つ偽の操作、keys.openpgp.orgは手元で立てるHTTPサーバで代える。
module PublishFixture
  ( Publishing (..)
  , FakeGitHub (..)
  , FakeKeybase (..)
  , Refusal (..)
  , Keyserver (..)
  , withPublishing
  , withKeyserver
  , servicesOf
  , fakeGitHubClient
  , fakeKeybaseClient
  , registerOnGitHub
  , readText
  ) where

import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Gpg (gpgEnvironment)
import GpgEarendel.Publish (Services (..))
import GpgEarendel.Publish.GitHub (GitHubClient (..), Registered (..))
import GpgEarendel.Publish.Keybase (KeybaseClient (..))
import GpgEarendel.Publish.Type (Target (..))
import Himari
import Network.HTTP.Types (status200, status404, status503)
import Network.Wai qualified as Wai
import Network.Wai.Handler.Warp qualified as Warp
import OfflineFixture (addDirectly, offlineGpg)
import System.Process.Typed qualified as Process

data Publishing = Publishing
  { target :: Target
  -- ^ 配る公開鍵。ファイルは`newer`を指す。
  , older :: FilePath
  -- ^ 署名の副鍵を足す前の公開鍵のファイル。送り先に古いものが載っている状態を作るのに使う。
  , newer :: FilePath
  -- ^ 署名の副鍵を足した後の公開鍵のファイル。
  , declaration :: FilePath
  -- ^ `newer`と同じディレクトリの`certificates.json`。中身はテストが書く。
  , gitHub :: FakeGitHub
  , keybase :: FakeKeybase
  }

-- | 偽のGitHubの状態。
data FakeGitHub = FakeGitHub
  { keys :: IORef [Registered]
  -- ^ 登録されている鍵。
  , calls :: IORef [Text]
  -- ^ 頼まれた操作。頼まれた順に並ぶ。
  , refusal :: IORef Refusal
  -- ^ 登録を断るか。
  , nextId :: IORef Int
  , keyId :: Text
  -- ^ 登録された鍵に付ける主鍵の鍵ID。テストが登録する公開鍵は1つの証明書のものだけである。
  }

-- | 偽のGitHubが登録を断るか。
data Refusal
  = Accepting
  | -- | 次の1回だけ断る。
    RefusingOnce
  | Refusing
  deriving stock (Eq, Show)

-- | 偽のKeybaseの状態。
data FakeKeybase = FakeKeybase
  { published :: IORef (Maybe ByteString)
  -- ^ Keybaseに載っている公開鍵。
  , keyring :: IORef (Maybe ByteString)
  -- ^ Keybaseが読む鍵束にある公開鍵。
  }

data PublishFixtureError
  = -- | 作ったはずの主鍵が一覧に無い。
    PrimaryNotFound
  | -- | 偽のGitHubが登録を断った。
    RegistrationRefused
  | -- | 偽のKeybaseが読む鍵束に公開鍵が無い。
    KeyringEmpty
  deriving stock (Eq, Show)

instance Exception PublishFixtureError

-- | 使い捨ての公開鍵と、偽の送り先を用意する。
withPublishing :: (MonadThrow m, MonadUnliftIO m) => (Publishing -> m a) -> m a
withPublishing action = withSystemTempDirectory "gpg-earendel-publish-test" \root -> do
  let home = root </> "home"
      key = root </> "key"
      older = key </> "older.asc"
      newer = key </> "test-public-key.asc"
  for_ [home, key] createDirectory
  setPermissions
    home
    (setOwnerSearchable True (setOwnerWritable True (setOwnerReadable True emptyPermissions)))
  environment <- gpgEnvironment
  let gpgconf verb =
        runProcess_
          (Process.setEnv environment (proc "gpgconf" ["--homedir", home, verb, "gpg-agent"]))
  fingerprint <- flip finally (gpgconf "--kill") do
    gpgconf "--launch"
    void
      ( offlineGpg
          home
          ["--quick-gen-key", "Publish <publish@example.com>", "ed25519", "cert", "20y"]
      )
    listing <- offlineGpg home ["--with-colons", "--list-keys"] >>= parseRecords
    primary <- case [field 10 r | r <- listing, r.kind == "fpr"] of
      found : _ -> pure found
      [] -> throwM PrimaryNotFound
    let export file =
          offlineGpg home ["--armor", "--export", convert primary]
            >>= writeBinaryFile file . TE.encodeUtf8
    export older
    void (addDirectly home primary "ed25519" "sign")
    export newer
    pure primary
  let keyId = T.takeEnd 16 fingerprint
  gitHub <- do
    keys <- newIORef []
    calls <- newIORef []
    refusal <- newIORef Accepting
    nextId <- newIORef 1
    pure FakeGitHub{keys, calls, refusal, nextId, keyId}
  keybase <- do
    published <- newIORef Nothing
    keyring <- newIORef Nothing
    pure FakeKeybase{published, keyring}
  action
    Publishing
      { target = Target{name = "test", path = newer, fingerprint, keyId}
      , older
      , newer
      , declaration = key </> "certificates.json"
      , gitHub
      , keybase
      }

-- | 偽のGitHubと偽のKeybaseへ繋ぐ。keys.openpgp.orgのURLは呼ぶ側が決める。
servicesOf :: (MonadIO m, MonadThrow m) => Publishing -> String -> Services m
servicesOf publishing keysOpenpgpOrg =
  Services
    { gitHub = fakeGitHubClient publishing.gitHub
    , keybase = fakeKeybaseClient publishing.keybase
    , keysOpenpgpOrg
    }

fakeGitHubClient :: (MonadIO m, MonadThrow m) => FakeGitHub -> GitHubClient m
fakeGitHubClient fake =
  GitHubClient
    { list = called "list" *> readIORef fake.keys
    , remove = \key -> do
        called ("remove " <> convert (show key))
        modifyIORef' fake.keys (filter (\(r :: Registered) -> r.id /= key))
    , add = \title armored -> do
        called ("add " <> title)
        readIORef fake.refusal >>= \case
          Accepting -> pure ()
          RefusingOnce -> writeIORef fake.refusal Accepting *> throwM RegistrationRefused
          Refusing -> throwM RegistrationRefused
        key <- atomicModifyIORef' fake.nextId (\next -> (next + 1, next))
        modifyIORef'
          fake.keys
          (<> [Registered{id = key, keyId = fake.keyId, name = Just title, rawKey = Just armored}])
    }
 where
  called operation = modifyIORef' fake.calls (<> [operation])

-- | 本物と同じく、更新は公開鍵をファイルからではなく鍵束から読む。
fakeKeybaseClient :: (MonadIO m, MonadThrow m) => FakeKeybase -> KeybaseClient m
fakeKeybaseClient fake =
  KeybaseClient
    { published = const (readIORef fake.published)
    , keyring = const (readIORef fake.keyring)
    , update =
        const
          ( readIORef fake.keyring
              >>= maybe (throwM KeyringEmpty) (writeIORef fake.published . Just)
          )
    }

-- | 公開鍵のファイルを、偽のGitHubへ`before`という名前で登録しておく。
registerOnGitHub :: (MonadIO m) => Publishing -> FilePath -> m ()
registerOnGitHub publishing file = do
  armored <- readText file
  key <- atomicModifyIORef' publishing.gitHub.nextId (\next -> (next + 1, next))
  modifyIORef'
    publishing.gitHub.keys
    ( <>
        [ Registered
            { id = key
            , keyId = publishing.gitHub.keyId
            , name = Just "before"
            , rawKey = Just armored
            }
        ]
    )

readText :: (MonadIO m) => FilePath -> m Text
readText path = TE.decodeUtf8Lenient <$> liftIO (B.readFile path)

-- | keys.openpgp.orgの代わりのHTTPサーバ。
data Keyserver = Keyserver
  { url :: String
  , stored :: IORef (Maybe Text)
  -- ^ 載っている公開鍵。
  , refusing :: IORef Bool
  -- ^ 真なら、メンテナンス中として送信を断る。
  }

-- | `POST /vks/v1/upload`の応答。
data UploadResponse = UploadResponse
  { keyFpr :: Text
  , status :: Map Text Text
  , token :: Text
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[FieldLabelModifier '[CamelToSnake]] UploadResponse

-- | VKSのAPIのうち、フィンガープリントでの取得と送信だけに応えるサーバを立てる。
--
-- 送られた公開鍵は、載っているものへ合わせずにそのまま置き換える。
withKeyserver :: (MonadUnliftIO m) => Text -> (Keyserver -> m a) -> m a
withKeyserver fingerprint action = do
  stored <- newIORef Nothing
  refusing <- newIORef False
  let json = [("Content-Type", "application/json")]
      application request respond =
        case (Wai.requestMethod request, Wai.pathInfo request) of
          ("GET", ["vks", "v1", "by-fingerprint", asked])
            | asked == fingerprint ->
                readIORef stored >>= \case
                  Just armored ->
                    respond
                      ( Wai.responseLBS
                          status200
                          [("Content-Type", "application/pgp-keys")]
                          (BL.fromStrict (TE.encodeUtf8 armored))
                      )
                  Nothing -> respond (Wai.responseLBS status404 [] "No key found")
          ("POST", ["vks", "v1", "upload"]) -> do
            refuse <- readIORef refusing
            body <- Wai.strictRequestBody request
            case eitherDecode @(Map Text Text) body of
              _
                | refuse ->
                    respond
                      (Wai.responseLBS status503 json (encode [aesonQQ|{"error": "maintenance"}|]))
              Right (preview (ix "keytext") -> Just keytext) -> do
                writeIORef stored (Just keytext)
                respond
                  ( Wai.responseLBS
                      status200
                      json
                      ( encode
                          UploadResponse
                            { keyFpr = fingerprint
                            , status = Map.singleton "publish@example.com" "published"
                            , token = "t"
                            }
                      )
                  )
              _ ->
                respond
                  (Wai.responseLBS status404 json (encode [aesonQQ|{"error": "bad request"}|]))
          _ -> respond (Wai.responseLBS status404 [] "not found")
  withRunInIO \runInIO ->
    Warp.testWithApplication (pure application) \port ->
      runInIO (action Keyserver{url = "http://127.0.0.1:" <> show port, stored, refusing})
