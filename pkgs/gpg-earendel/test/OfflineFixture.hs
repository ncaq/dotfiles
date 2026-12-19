-- | 主鍵の秘密鍵を置いている鍵束を、テストのために作る道具。
--
-- 主鍵にはパスフレーズを付け、決まった応答を返すだけの偽のpinentryを用意する。
-- 本物のpinentryは人の入力を待つので、テストでは使えない。
module OfflineFixture
  ( Scratch (..)
  , passphrase
  , withScratch
  , offlineGpg
  , offlineGpgWithInput
  , addDirectly
  , addExpired
  , makeStale
  , subkeysOf
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Certificate
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Gpg
import Himari
import System.Process.Typed qualified as Process

data Scratch = Scratch
  { home :: FilePath
  -- ^ 主鍵の秘密鍵を置いている鍵束。
  , primary :: Text
  -- ^ 主鍵のフィンガープリント。
  , encryption :: Text
  -- ^ 最初からある暗号の副鍵のフィンガープリント。`old`というholderが持っている。
  , publicKey :: FilePath
  -- ^ 公開鍵のファイル。隣に`holders.json`がある。
  , holdersFile :: FilePath
  , pinentry :: FilePath
  -- ^ 正しいパスフレーズを返すpinentry。
  , wrongPinentry :: FilePath
  -- ^ 誤ったパスフレーズを返すpinentry。
  , cancellingPinentry :: FilePath
  -- ^ 入力の取り消しを返すpinentry。
  , work :: FilePath
  -- ^ 書き出しに使える空のディレクトリ。
  }

-- | 主鍵のパスフレーズ。空白とパーセントも正しく渡ることを確かめるために入れる。
passphrase :: Text
passphrase = "scratch 100% passphrase"

-- | 主鍵の鍵束でgpgを呼ぶ。パスフレーズは標準入力から渡す。
--
-- 開発環境ではgpg-vaultの設定でgpgがagentを自分では起動しないので、
-- 呼ぶ前に`gpgconf --launch`でagentを起動しておく。
offlineGpg :: (MonadUnliftIO m) => FilePath -> [String] -> m Text
offlineGpg home args =
  offlineGpgWithInput
    home
    (passphrase <> "\n")
    (["--pinentry-mode", "loopback", "--passphrase-fd", "0"] <> args)

-- | 主鍵の鍵束で、標準入力を渡してgpgを呼ぶ。`--edit-key`の操作を標準入力から与えるのに使う。
offlineGpgWithInput :: (MonadUnliftIO m) => FilePath -> Text -> [String] -> m Text
offlineGpgWithInput home input args = do
  environment <- gpgEnvironment
  (out, _) <-
    readProcess_
      ( proc "gpg" (["--homedir", home, "--batch"] <> args)
          & Process.setEnv environment
          & setStdin (byteStringInput (BL.fromStrict (TE.encodeUtf8 input)))
      )
  pure (TE.decodeUtf8Lenient (BL.toStrict out))

-- | 公開鍵のファイルだけが進んでいて、主鍵の鍵束が古い状態を作る。
--
-- 鍵束を複製してから、元の鍵束でユーザIDを足して公開鍵のファイルへ書き出す。
-- 返す`Scratch`は複製した古い鍵束を指し、公開鍵のファイルは進んだ方のままになる。
-- 主鍵の鍵束の古い写しを繋いでしまった場合を再現する。
makeStale :: (MonadUnliftIO m) => Scratch -> m Scratch
makeStale scratch = do
  let stale = takeDirectory scratch.home </> "stale-home"
      gpgconf verb = runProcess_ (proc "gpgconf" ["--homedir", scratch.home, verb, "gpg-agent"])
  runProcess_ (proc "cp" ["-a", scratch.home, stale])
  bracket_ (gpgconf "--launch") (gpgconf "--kill") do
    void
      ( offlineGpg
          scratch.home
          ["--quick-add-uid", convert scratch.primary, "Later <later@example.com>"]
      )
    exported <- offlineGpg scratch.home ["--armor", "--export", convert scratch.primary]
    writeBinaryFile scratch.publicKey (TE.encodeUtf8 exported)
  pure scratch{home = stale}

-- | テストの鍵束を作る途中の失敗。
data ScratchError
  = -- | 作ったはずの主鍵のフィンガープリントが一覧に無い。
    PrimaryNotFound
  | -- | 副鍵を足したのに、gpgが足した鍵のフィンガープリントを知らせなかった。
    CreatedKeyNotFound
  | -- | 公開鍵のファイルの証明書が1つではない。
    NotSingleCertificate
  deriving stock (Eq, Show)

instance Exception ScratchError

-- | 主鍵の鍵束に、`issue`を通さずに副鍵を足して、足した副鍵のフィンガープリントを返す。
--
-- agentは呼ぶ側が起動しておく。
addDirectly :: (MonadThrow m, MonadUnliftIO m) => FilePath -> Text -> String -> String -> m Text
addDirectly = addAt []

-- | 主鍵の鍵束に、既に期限の切れた副鍵を足して、足した副鍵のフィンガープリントを返す。
--
-- 主鍵は2020年に作っているので、2021年に1年の期限で作れば、今は期限が切れている。
-- 期限が切れるのを待たずに済む。
-- agentは呼ぶ側が起動しておく。
addExpired :: (MonadThrow m, MonadUnliftIO m) => FilePath -> Text -> String -> String -> m Text
addExpired = addAt ["--faked-system-time", "20210101T000000!"]

-- | `timeArgs`の時刻の指定を付けて、副鍵を足す。有効期限は1年にする。
addAt
  :: (MonadThrow m, MonadUnliftIO m) => [String] -> FilePath -> Text -> String -> String -> m Text
addAt timeArgs home primary algorithm usage = do
  out <-
    offlineGpg
      home
      (timeArgs <> ["--status-fd", "1", "--quick-add-key", convert primary, algorithm, usage, "1y"])
  case [f | ["[GNUPG:]", "KEY_CREATED", _, f] <- T.words <$> T.lines out] of
    [fingerprint] -> pure fingerprint
    _ -> throwM CreatedKeyNotFound

-- | 主鍵を作る時刻。期限の切れた副鍵を後から足せるように、過去にする。
past :: [String]
past = ["--faked-system-time", "20200101T000000!"]

-- | 主鍵と暗号の副鍵のある鍵束と、その公開鍵のファイルと`holders.json`を作る。
--
-- 終わる時にagentを止める。
-- 途中で`issue`がagentを止めていても、gpgを呼び直せるように毎回起動する。
withScratch :: (MonadThrow m, MonadUnliftIO m) => (Scratch -> m a) -> m a
withScratch action = withSystemTempDirectory "gpg-earendel-offline-test" \root -> do
  let home = root </> "home"
      key = root </> "key"
      work = root </> "work"
      publicKey = key </> "test-public-key.asc"
      holdersFile = key </> "holders.json"
  for_ [home, key, work] createDirectory
  setPermissions
    home
    (setOwnerSearchable True (setOwnerWritable True (setOwnerReadable True emptyPermissions)))
  environment <- gpgEnvironment
  let gpgconf verb =
        runProcess_
          (Process.setEnv environment (proc "gpgconf" ["--homedir", home, verb, "gpg-agent"]))
  flip finally (gpgconf "--kill") do
    gpgconf "--launch"
    void
      ( offlineGpg
          home
          (past <> ["--quick-gen-key", "Scratch <scratch@example.com>", "ed25519", "cert", "20y"])
      )
    listing <- offlineGpg home ["--with-colons", "--list-keys"] >>= parseRecords
    primary <- case [field 10 r | r <- listing, r.kind == "fpr"] of
      fingerprint : _ -> pure fingerprint
      [] -> throwM PrimaryNotFound
    encryption <- addDirectly home primary "cv25519" "encr"
    exported <- offlineGpg home ["--armor", "--export", convert primary]
    writeBinaryFile publicKey (TE.encodeUtf8 exported)
    writeBinaryFile
      holdersFile
      (TE.encodeUtf8 ("{ \"holders\": { \"old\": { \"keys\": [\"" <> encryption <> "\"] } } }\n"))
    pinentry <-
      writePinentry (root </> "pinentry") ["echo 'D scratch 100%25 passphrase'", "echo OK"]
    wrongPinentry <- writePinentry (root </> "wrong-pinentry") ["echo 'D wrong'", "echo OK"]
    cancellingPinentry <-
      writePinentry (root </> "cancelling-pinentry") ["echo 'ERR 83886179 Operation cancelled'"]
    gpgconf "--kill"
    action
      Scratch
        { home
        , primary
        , encryption
        , publicKey
        , holdersFile
        , pinentry
        , wrongPinentry
        , cancellingPinentry
        , work
        }

-- | `GETPIN`に`getpin`の行で応え、他の命令には`OK`を返すだけのpinentryを書く。
writePinentry :: (MonadIO m) => FilePath -> [Text] -> m FilePath
writePinentry path getpin = do
  writeBinaryFile
    path
    ( TE.encodeUtf8
        ( T.unlines
            ( [ "#!/bin/sh"
              , "echo 'OK fake pinentry'"
              , "while IFS= read -r line; do"
              , "  case \"$line\" in"
              , "    GETPIN*)"
              ]
                <> fmap ("      " <>) getpin
                <> [ "      ;;"
                   , "    BYE*)"
                   , "      echo OK"
                   , "      exit 0"
                   , "      ;;"
                   , "    *)"
                   , "      echo OK"
                   , "      ;;"
                   , "  esac"
                   , "done"
                   ]
            )
        )
    )
  permissions <- getPermissions path
  setPermissions path (setOwnerExecutable True permissions)
  pure path

-- | 公開鍵のファイルの、ただ1つの証明書の副鍵の、フィンガープリントと能力。
--
-- 能力は`csea`の文字で並べる。
subkeysOf :: (MonadThrow m, MonadUnliftIO m) => FilePath -> m [(Text, String)]
subkeysOf path = do
  keyring <- runSimpleNoLogEnv (loadVerifiers [] >>= (`readKeyring` path))
  case keyring.certificates of
    [certificate] ->
      pure (fmap (\(k :: PublicKey) -> (k.fingerprint, letters k.capabilities)) certificate.subkeys)
    _ -> throwM NotSingleCertificate

-- | 能力を`csea`の文字で並べる。
letters :: Capabilities -> String
letters c =
  [l | (l, True) <- [('c', c.certify), ('s', c.sign), ('e', c.encrypt), ('a', c.authenticate)]]
