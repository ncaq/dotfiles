-- | 公開鍵の配布のテストのための、使い捨ての公開鍵と偽の送り先。
--
-- 本物の送り先へは繋がない。
-- GitHubとKeybaseは状態を`IORef`に持つ偽の操作、keys.openpgp.orgは手元で立てるHTTPサーバで代える。
module PublishFixture
  ( Material (..)
  , material
  , withMaterial
  , Publishing (..)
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
import System.Process.Typed qualified as Process
import Test.Sandwich (HasLabel, Label (..), getContext)

-- | 1つの証明書の、状態の違う書き出し。全てのテストで共有するので、書き換えない。
--
-- `older`から`certified`までは、並べた順に手を加えた公開鍵で、
-- 後ろのものは前のものにあるものを全て持っている。
-- `uidless`と`secret`はこの積み重ねには入らず、公開鍵として配れないものの例である。
data Material = Material
  { fingerprint :: Text
  -- ^ 主鍵のフィンガープリント。
  , older :: FilePath
  -- ^ 署名の副鍵を足す前の公開鍵のファイル。送り先に古いものが載っている状態を作るのに使う。
  , newer :: FilePath
  -- ^ 署名の副鍵を足した後の公開鍵のファイル。
  , extended :: FilePath
  -- ^ `newer`から、主鍵の期限を延ばしたもの。
  , revoked :: FilePath
  -- ^ `extended`から、署名の副鍵を失効させたもの。
  , certified :: FilePath
  -- ^ `revoked`から、別の主鍵にユーザIDを証明させたもの。
  , uidless :: FilePath
  -- ^ `certified`から、ユーザIDを全て落としたもの。
  -- ユーザIDもそれへの証明も持たないので、gpgは取り込まずに捨てる。
  , secret :: FilePath
  -- ^ 秘密鍵を書き出したもの。公開鍵のファイルと取り違えた場合に使う。
  }
  deriving stock (Eq, Show)

material :: Label "material" Material
material = Label

data Publishing = Publishing
  { target :: Target
  -- ^ 配る公開鍵。ファイルは`newer`を指す。
  , newer :: FilePath
  -- ^ `files.newer`を、このテストだけのディレクトリへ写したもの。
  -- 他のテストに響かないので、書き換えても消してもよい。
  , files :: Material
  -- ^ 全てのテストで共有している公開鍵のファイル。書き換えない。
  , declaration :: FilePath
  -- ^ テストごとのディレクトリの`certificates.json`。中身はテストが書く。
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
  = -- | 作ったはずの鍵が一覧に無い。値は探したユーザID。
    KeyNotFound String
  | -- | 偽のGitHubが登録を断った。
    RegistrationRefused
  | -- | 偽のKeybaseが読む鍵束に公開鍵が無い。
    KeyringEmpty
  deriving stock (Eq, Show)

instance Exception PublishFixtureError

-- | 使い捨ての証明書を作って、状態の違う書き出しを用意する。
--
-- 鍵は副鍵を発行する時の既定と同じRSA 4096で作る。
-- 作るのに時間がかかるので、テストごとには作らずに、一度作ったものを全てのテストで共有する。
withMaterial :: (MonadThrow m, MonadUnliftIO m) => (Material -> m a) -> m a
withMaterial action = withSystemTempDirectory "gpg-earendel-publish-material" \home -> do
  -- 鍵束は一時的なディレクトリそのものにする。
  -- 作られた時から本人しか読めないので、gpgが権限を咎めない。
  let key = home </> "key"
      file name = key </> name
  createDirectory key
  environment <- gpgEnvironment
  let gpgconf verb =
        runProcess_
          (Process.setEnv environment (proc "gpgconf" ["--homedir", home, verb, "gpg-agent"]))
      base = ["--homedir", home, "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]
      -- 標準エラー出力も受け取って、gpgの経過の文をテストの出力へ流さない。
      -- 失敗した時は、受け取ったものが例外に入る。
      gpgWith input args =
        BL.toStrict . fst
          <$> readProcess_
            ( proc "gpg" (base <> args)
                & Process.setEnv environment
                & setStdin (byteStringInput input)
            )
      gpg = gpgWith ""
      fingerprintOf userId = do
        listing <- gpg ["--with-colons", "--list-keys", userId]
        records <- parseRecords (TE.decodeUtf8Lenient listing)
        maybe
          (throwM (KeyNotFound userId))
          pure
          (headMay [field 10 r | r <- records, r.kind == "fpr"])
  flip finally (gpgconf "--kill") do
    gpgconf "--launch"
    -- 主鍵は過去の日時に作る。
    -- 期限を延ばす時の自己署名が、作った時の自己署名より確実に新しくなるようにするためである。
    void
      ( gpg
          [ "--faked-system-time"
          , "20200101T000000!"
          , "--quick-gen-key"
          , "Publish <publish@example.com>"
          , "rsa4096"
          , "cert"
          , "20y"
          ]
      )
    fingerprint <- fingerprintOf "publish@example.com"
    let primary = convert fingerprint
        export name = do
          gpg ["--armor", "--export", primary] >>= writeBinaryFile (file name)
          pure (file name)
    older <- export "older.asc"
    void (gpg ["--quick-add-key", primary, "rsa4096", "sign", "2y"])
    newer <- export "newer.asc"
    void (gpg ["--quick-set-expire", primary, "30y"])
    extended <- export "extended.asc"
    -- 1番目の副鍵を失効させる`--edit-key`への入力。
    -- `revkey`の直後に確認が来て、その後に理由の番号と、空行で終わる説明が続く。
    void
      ( gpgWith
          "key 1\nrevkey\ny\n1\n\ny\nsave\n"
          ["--command-fd", "0", "--edit-key", primary]
      )
    revoked <- export "revoked.asc"
    void (gpg ["--quick-gen-key", "Certifier <certifier@example.com>", "rsa4096", "cert", "1y"])
    certifier <- fingerprintOf "certifier@example.com"
    void (gpg ["--local-user", convert certifier <> "!", "--quick-sign-key", primary])
    certified <- export "certified.asc"
    let uidless = file "uidless.asc"
        secret = file "secret.asc"
    gpg ["--armor", "--export", "--export-filter", "keep-uid=uid = nobody", primary]
      >>= writeBinaryFile uidless
    gpg ["--armor", "--export-secret-keys", primary] >>= writeBinaryFile secret
    action Material{fingerprint, older, newer, extended, revoked, certified, uidless, secret}

-- | 共有している公開鍵と、このテストだけの偽の送り先を用意する。
withPublishing
  :: (HasLabel context "material" Material, MonadReader context m, MonadUnliftIO m)
  => (Publishing -> m a) -> m a
withPublishing action = withSystemTempDirectory "gpg-earendel-publish-test" \root -> do
  files <- getContext material
  -- 配る公開鍵は、テストごとのディレクトリへ写したものにする。
  -- 宣言のファイルから相対パスで指せて、テストが消しても他のテストに響かない。
  let keyId = T.takeEnd 16 files.fingerprint
      newer = root </> "test-public-key.asc"
  copyFile files.newer newer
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
      { target =
          Target{name = "test", path = newer, fingerprint = files.fingerprint, keyId}
      , newer
      , files
      , declaration = root </> "certificates.json"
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
