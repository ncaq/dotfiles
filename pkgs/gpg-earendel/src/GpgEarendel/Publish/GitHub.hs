-- | GitHubのアカウントに登録するGPG鍵の更新。
--
-- GitHubには登録した公開鍵を更新する操作が無く、消してから登録し直すしかない。
-- その間は、その鍵の署名が`Unverified`になる。
-- 既に同じものが載っている時に消さないように、先に載っているものと比べる。
-- GitHubは登録した時の公開鍵をそのまま返すので、比べるのにも、失敗した時に戻すのにも使える。
module GpgEarendel.Publish.GitHub
  ( GitHubClient (..)
  , Registered (..)
  , ghClient
  , decodeRegistered
  , publishToGitHub
  ) where

import Data.ByteString qualified as B
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Gpg (noveltiesOver)
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.Tool (runTool)
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import GpgEarendel.Status (noveltyName)
import Himari

-- | GitHubに登録されているGPG鍵。`GET /user/gpg_keys`の要素のうち、使うものだけを読む。
data Registered = Registered
  { id :: Int
  , keyId :: Text
  -- ^ 主鍵の鍵ID。
  , name :: Maybe Text
  -- ^ 登録した時に付けた名前。
  , rawKey :: Maybe Text
  -- ^ 登録した時の公開鍵。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[FieldLabelModifier '[CamelToSnake]] Registered

-- | GitHubのアカウントのGPG鍵への操作。
--
-- 本物は`ghClient`で、テストでは偽のものへ差し替える。
data GitHubClient m = GitHubClient
  { list :: m [Registered]
  -- ^ 登録されている鍵。
  , remove :: Int -> m ()
  -- ^ `id`の鍵を消す。
  , add :: Text -> Text -> m ()
  -- ^ 名前を付けて、ASCII armorの公開鍵を登録する。
  }

-- | `gh`を呼ぶ本物の操作。
--
-- GitHubとのやり取りを`gh`に任せるのは、認証と権限(`admin:gpg_key`)の管理を任せられるためである。
ghClient :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> GitHubClient m
ghClient gh =
  GitHubClient
    { list = do
        -- 1ページに収まらないほど鍵を登録することは考えない。
        let args = ["api", "user/gpg_keys?per_page=100"]
        runTool gh args >>= either (throwM . InvalidToolOutput gh args) pure . decodeRegistered
    , remove = \key -> void (runTool gh ["api", "--method", "DELETE", "user/gpg_keys/" <> show key])
    , add = \title armored -> withSystemTempDirectory "gpg-earendel-github" \directory -> do
        -- `-F`は`@`で始まる値をファイルから読む。
        -- 公開鍵をコマンドライン引数にそのまま書くと、長さの上限に掛かることがある。
        let file = directory </> "public-key.asc"
        writeBinaryFile file (TE.encodeUtf8 armored)
        void
          ( runTool
              gh
              [ "api"
              , "--method"
              , "POST"
              , "user/gpg_keys"
              , "-f"
              , "name=" <> convert title
              , "-F"
              , "armored_public_key=@" <> file
              ]
          )
    }

-- | `GET /user/gpg_keys`の応答を読む。
decodeRegistered :: ByteString -> Either String [Registered]
decodeRegistered = eitherDecodeStrict

-- | 公開鍵のファイルを、GitHubのアカウントのGPG鍵として登録する。
publishToGitHub
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => GitHubClient m -> Bool -> Target -> m Outcome
publishToGitHub client dryRun target = do
  registered <- client.list
  case find (\(r :: Registered) -> T.toUpper r.keyId == T.toUpper target.keyId) registered of
    Nothing
      | dryRun -> pure WouldUpdate
      | otherwise -> Updated <$ (readArmored target.path >>= client.add title)
    Just old -> do
      -- 登録した時の公開鍵が返らなければ比べられないので、登録し直す。
      missing <- for old.rawKey \raw -> noveltiesOver (TE.encodeUtf8 raw) target.path
      if
        | missing == Just [] -> pure AlreadyCurrent
        | dryRun -> pure WouldUpdate
        | otherwise -> do
            for_ missing \novelties ->
              logInfoN ("GitHubに無いもの: " <> convert (unwords (fmap noveltyName novelties)))
            armored <- readArmored target.path
            Updated <$ replace client title armored old
 where
  title = convert (takeFileName target.path)

-- | 公開鍵のファイルを文字列として読む。GitHubはASCII armorのものしか受け付けない。
readArmored :: (MonadIO m, MonadThrow m) => FilePath -> m Text
readArmored path =
  liftIO (B.readFile path) >>= either (const (throwM (NotArmored path))) pure . TE.decodeUtf8'

-- | 登録されている公開鍵を消して、新しい公開鍵を登録する。
--
-- 登録に失敗したら、消した公開鍵を登録し直してから失敗を伝える。
-- 消したままにすると、この証明書の署名が全て`Unverified`になるためである。
replace :: (MonadThrow m, MonadUnliftIO m) => GitHubClient m -> Text -> Text -> Registered -> m ()
replace client title armored old = do
  client.remove old.id
  tryAny (client.add title armored) >>= \case
    Right () -> pure ()
    Left failure -> do
      restored <- for old.rawKey (tryAny . client.add (fromMaybe title old.name))
      throwM case restored of
        Just (Right ()) -> GitHubRestored (displayException failure)
        Just (Left restoreFailure) ->
          GitHubLost (displayException failure) (displayException restoreFailure)
        Nothing ->
          GitHubLost
            (displayException failure)
            "GitHubが登録した時の公開鍵を返さなかったので、登録し直せません"
