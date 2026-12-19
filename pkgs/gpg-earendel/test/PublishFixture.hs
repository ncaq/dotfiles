-- | 公開鍵の配布のテストのための、使い捨ての公開鍵と偽の送り先。
--
-- 本物の送り先へは繋がない。
-- GitHubは偽の`gh`、Keybaseは偽の`keybase`、keys.openpgp.orgは手元で立てるHTTPサーバで代える。
module PublishFixture
  ( Publishing (..)
  , Keyserver (..)
  , withPublishing
  , withKeyserver
  , registerOnGitHub
  , githubKeys
  , githubCalls
  , importToKeyring
  , putOnKeybase
  , onKeybase
  , readText
  ) where

import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as BL
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Gpg (gpgEnvironment)
import GpgEarendel.Publish.GitHub (Registered)
import GpgEarendel.Publish.Type (Services (..), Target (..))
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
  , services :: Services
  -- ^ 偽の`gh`と偽の`keybase`。keys.openpgp.orgはどこにも繋がらないURLにしてある。
  , state :: FilePath
  -- ^ 偽の送り先が状態を置くディレクトリ。
  -- `refuse-once`を置くと偽の`gh`は次の登録を1回だけ断り、`refuse`を置くと断り続ける。
  }

data PublishFixtureError
  = -- | 作ったはずの主鍵が一覧に無い。
    PrimaryNotFound
  | -- | 偽の`gh`が置いた鍵の一覧を読めない。
    InvalidKeys String
  deriving stock (Eq, Show)

instance Exception PublishFixtureError

-- | 使い捨ての公開鍵と、偽の送り先を用意する。
withPublishing :: (MonadThrow m, MonadUnliftIO m) => (Publishing -> m a) -> m a
withPublishing action = withSystemTempDirectory "gpg-earendel-publish-test" \root -> do
  let home = root </> "home"
      keyring = root </> "keyring"
      key = root </> "key"
      store = root </> "state"
      older = key </> "older.asc"
      newer = key </> "test-public-key.asc"
  for_ [home, keyring, key, store] createDirectory
  for_ [home, keyring] \directory ->
    setPermissions
      directory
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
  writeBinaryFile (store </> "keys.json") "[]\n"
  writeBinaryFile (store </> "next-id") "1\n"
  gh <- writeScript (root </> "gh") (fakeGh store)
  keybase <- writeScript (root </> "keybase") (fakeKeybase store keyring)
  action
    Publishing
      { target =
          Target
            { name = "test"
            , path = newer
            , fingerprint
            , keyId = T.takeEnd 16 fingerprint
            }
      , older
      , newer
      , declaration = key </> "certificates.json"
      , services =
          Services
            { gh
            , keybase
            , keysOpenpgpOrg = "http://127.0.0.1:1"
            , keyringHome = Just keyring
            }
      , state = store
      }

writeScript :: (MonadIO m) => FilePath -> [Text] -> m FilePath
writeScript path content = do
  writeBinaryFile path (TE.encodeUtf8 (T.unlines content))
  permissions <- getPermissions path
  setPermissions path (setOwnerExecutable True permissions)
  pure path

-- | `gh api`のうち、GPG鍵の一覧と登録と削除だけに応える偽の`gh`。
--
-- 登録されている鍵は`keys.json`に、本物の`GET /user/gpg_keys`と同じ形で置く。
-- 呼ばれた操作は`calls`に1行ずつ書き足す。
fakeGh :: FilePath -> [Text]
fakeGh store =
  [ "#!/bin/sh"
  , "set -eu"
  , "state=" <> quoted store
  , "[ \"$1\" = api ] || exit 64"
  , "shift"
  , "method=GET"
  , "path="
  , "name="
  , "file="
  , "while [ $# -gt 0 ]; do"
  , "  case \"$1\" in"
  , "    --method) method=$2; shift 2 ;;"
  , "    -f) name=${2#name=}; shift 2 ;;"
  , "    -F) file=${2#armored_public_key=@}; shift 2 ;;"
  , "    *) path=$1; shift ;;"
  , "  esac"
  , "done"
  , "echo \"$method $path\" >> \"$state/calls\""
  , "case \"$method $path\" in"
  , "  'GET user/gpg_keys?per_page=100')"
  , "    cat \"$state/keys.json\""
  , "    ;;"
  , "  'DELETE user/gpg_keys/'*)"
  , "    jq --argjson id \"${path##*/}\" 'map(select(.id != $id))' \"$state/keys.json\" \\"
  , "      > \"$state/keys.tmp\""
  , "    mv \"$state/keys.tmp\" \"$state/keys.json\""
  , "    ;;"
  , "  'POST user/gpg_keys')"
  , "    if [ -e \"$state/refuse-once\" ]; then"
  , "      rm \"$state/refuse-once\""
  , "      echo 'refused once' >&2"
  , "      exit 1"
  , "    fi"
  , "    if [ -e \"$state/refuse\" ]; then"
  , "      echo 'refused' >&2"
  , "      exit 1"
  , "    fi"
  , "    mkdir -p -m 700 \"$state/gnupg\""
  , "    key_id=$("
  , "      gpg --batch --no-autostart --homedir \"$state/gnupg\" \\"
  , "        --show-keys --with-colons \"$file\" \\"
  , "        | grep '^pub' | cut -d: -f5"
  , "    )"
  , "    id=$(cat \"$state/next-id\")"
  , "    echo $((id + 1)) > \"$state/next-id\""
  , "    jq --argjson id \"$id\" --arg key_id \"$key_id\" --arg name \"$name\" \\"
  , "      --rawfile raw \"$file\" \\"
  , "      '. + [{id: $id, key_id: $key_id, name: $name, raw_key: $raw}]' \\"
  , "      \"$state/keys.json\" > \"$state/keys.tmp\""
  , "    mv \"$state/keys.tmp\" \"$state/keys.json\""
  , "    ;;"
  , "  *)"
  , "    echo \"unexpected: $method $path\" >&2"
  , "    exit 64"
  , "    ;;"
  , "esac"
  ]

-- | `pgp export`と`pgp update`だけに応える偽の`keybase`。
--
-- 載っている公開鍵は`keybase.asc`に置く。
-- 本物と同じく、`pgp update`は公開鍵をファイルからではなく鍵束から読む。
fakeKeybase :: FilePath -> FilePath -> [Text]
fakeKeybase store keyring =
  [ "#!/bin/sh"
  , "set -eu"
  , "state=" <> quoted store
  , "case \"$1 $2\" in"
  , "  'pgp export')"
  , "    if [ -e \"$state/keybase.asc\" ]; then cat \"$state/keybase.asc\"; fi"
  , "    ;;"
  , "  'pgp update')"
  , "    gpg --batch --no-autostart --homedir "
      <> quoted keyring
      <> " --armor --export \"$3\" > \"$state/keybase.asc\""
  , "    ;;"
  , "  *)"
  , "    echo \"unexpected: $*\" >&2"
  , "    exit 64"
  , "    ;;"
  , "esac"
  ]

-- | シェルの単一引用符で囲む。一時的なディレクトリのパスに単一引用符は入らない。
quoted :: FilePath -> Text
quoted path = "'" <> convert path <> "'"

-- | 公開鍵のファイルを、偽のGitHubへ登録しておく。
registerOnGitHub :: (MonadIO m) => Publishing -> FilePath -> m ()
registerOnGitHub publishing file = do
  runProcess_
    ( proc
        publishing.services.gh
        [ "api"
        , "--method"
        , "POST"
        , "user/gpg_keys"
        , "-f"
        , "name=before"
        , "-F"
        , "armored_public_key=@" <> file
        ]
    )
  -- テストが見るのは配布が呼んだ操作だけなので、用意のための呼び出しは消す。
  removeFile (publishing.state </> "calls")

-- | 偽のGitHubに登録されている鍵。
githubKeys :: (MonadIO m, MonadThrow m) => Publishing -> m [Registered]
githubKeys publishing =
  liftIO (B.readFile (publishing.state </> "keys.json"))
    >>= either (throwM . InvalidKeys) pure . eitherDecodeStrict

-- | 配布が偽の`gh`に頼んだ操作。
githubCalls :: (MonadIO m) => Publishing -> m [Text]
githubCalls publishing = do
  let path = publishing.state </> "calls"
  exists <- doesFileExist path
  if exists then T.lines <$> readText path else pure []

-- | 公開鍵のファイルを、Keybaseが読む鍵束へ取り込む。
importToKeyring :: (MonadIO m) => Publishing -> FilePath -> m ()
importToKeyring publishing file =
  for_ publishing.services.keyringHome \home ->
    void
      ( readProcess_
          (proc "gpg" ["--batch", "--no-autostart", "--homedir", home, "--import", file])
      )

-- | 公開鍵のファイルを、偽のKeybaseに載せておく。
putOnKeybase :: (MonadIO m) => Publishing -> FilePath -> m ()
putOnKeybase publishing file = copyFile file (publishing.state </> "keybase.asc")

-- | 偽のKeybaseに載っている公開鍵のファイル。
onKeybase :: Publishing -> FilePath
onKeybase publishing = publishing.state </> "keybase.asc"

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
              _ | refuse -> respond (Wai.responseLBS status503 json "{\"error\":\"maintenance\"}")
              Right (preview (ix "keytext") -> Just keytext) -> do
                writeIORef stored (Just keytext)
                respond
                  ( Wai.responseLBS
                      status200
                      json
                      ( BL.fromStrict
                          ( TE.encodeUtf8
                              ( "{\"key_fpr\":\""
                                  <> fingerprint
                                  <> "\",\"status\":{\"publish@example.com\":\"published\"}"
                                  <> ",\"token\":\"t\"}"
                              )
                          )
                      )
                  )
              _ -> respond (Wai.responseLBS status404 json "{\"error\":\"bad request\"}")
          _ -> respond (Wai.responseLBS status404 [] "not found")
  withRunInIO \runInIO ->
    Warp.testWithApplication (pure application) \port ->
      runInIO (action Keyserver{url = "http://127.0.0.1:" <> show port, stored, refusing})
