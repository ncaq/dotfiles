-- | GitHubのアカウントに登録するGPG鍵の更新。
--
-- GitHubには登録した公開鍵を更新する操作が無く、消してから登録し直すしかない。
-- その間は、その鍵の署名が`Unverified`になる。
-- 既に同じものが載っている時に消さないように、先に載っているものと比べる。
-- GitHubは登録した時の公開鍵をそのまま返すので、比べるのにも、失敗した時に戻すのにも使える。
--
-- GitHubとのやり取りは`gh`に任せる。認証と権限(`admin:gpg_key`)の管理を任せられるためである。
module GpgEarendel.Publish.GitHub
  ( Registered (..)
  , publishToGitHub
  ) where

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

-- | 公開鍵のファイルを、GitHubのアカウントのGPG鍵として登録する。
publishToGitHub
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> Bool -> Target -> m Outcome
publishToGitHub gh dryRun target = do
  -- 1ページに収まらないほど鍵を登録することは考えない。
  let listArgs = ["api", "user/gpg_keys?per_page=100"]
  listing <- runTool gh listArgs
  registered <-
    either (throwM . InvalidToolOutput gh listArgs) pure (eitherDecodeStrict @[Registered] listing)
  case find (\(r :: Registered) -> T.toUpper r.keyId == T.toUpper target.keyId) registered of
    Nothing
      | dryRun -> pure WouldUpdate
      | otherwise -> Updated <$ add gh title target.path
    Just old -> do
      -- 登録した時の公開鍵が返らなければ比べられないので、登録し直す。
      missing <- for old.rawKey \raw -> noveltiesOver (TE.encodeUtf8 raw) target.path
      if
        | missing == Just [] -> pure AlreadyCurrent
        | dryRun -> pure WouldUpdate
        | otherwise -> do
            for_ missing \novelties ->
              logInfoN ("GitHubに無いもの: " <> convert (unwords (fmap noveltyName novelties)))
            Updated <$ replace gh title target.path old
 where
  title = convert (takeFileName target.path)

-- | 公開鍵のファイルを登録する。
--
-- `-F`は`@`で始まる値をファイルから読む。
add :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> Text -> FilePath -> m ()
add gh title path =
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
        , "armored_public_key=@" <> path
        ]
    )

-- | 登録されている公開鍵を消して、公開鍵のファイルを登録する。
--
-- 登録に失敗したら、消した公開鍵を登録し直してから失敗を伝える。
-- 消したままにすると、この証明書の署名が全て`Unverified`になるためである。
replace
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => FilePath -> Text -> FilePath -> Registered -> m ()
replace gh title path old = do
  void (runTool gh ["api", "--method", "DELETE", "user/gpg_keys/" <> show old.id])
  tryAny (add gh title path) >>= \case
    Right () -> pure ()
    Left failure -> do
      restored <- for old.rawKey (tryAny . restore)
      throwM case restored of
        Just (Right ()) -> GitHubRestored (displayException failure)
        Just (Left restoreFailure) ->
          GitHubLost (displayException failure) (displayException restoreFailure)
        Nothing ->
          GitHubLost
            (displayException failure)
            "GitHubが登録した時の公開鍵を返さなかったので、登録し直せません"
 where
  restore raw = withSystemTempDirectory "gpg-earendel-github" \directory -> do
    let file = directory </> "restore.asc"
    writeBinaryFile file (TE.encodeUtf8 raw)
    add gh (fromMaybe title old.name) file
