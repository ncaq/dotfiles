-- | 購読する全てのリポジトリを並べた設定ファイル。
--
-- home-managerのモジュールが以下の形のJSONを書き出して、このコマンドへ渡す。
--
-- > {"repositories": {"<名前>": {"url": "...", "path": "...", "partialCloneFilter": "..."}}}
module GitRepoSubscribe.Config
  ( Config (..)
  , loadConfig
  , parseConfig
  ) where

import Data.List (isPrefixOf)
import Data.Text.IO.Utf8 qualified
import GitRepoSubscribe.Failure (ConfigError (..))
import GitRepoSubscribe.Repository (Repository (..))
import GitRepoSubscribe.WorktreePath (worktreeFilePath)
import Himari

-- | 検証済みの設定。
newtype Config = Config
  { repositories :: Map Text Repository
  -- ^ 名前ごとの購読。名前はログでリポジトリを示すのに使う。
  }
  deriving stock (Eq, Show)

instance FromJSON Config where
  parseJSON = withObject "Config" \o -> Config <$> o .: "repositories"

-- | 設定ファイルを読んで検証する。
loadConfig :: (MonadIO m, MonadThrow m) => FilePath -> m Config
loadConfig = liftIO . Data.Text.IO.Utf8.readFile >=> parseConfig

-- | 設定のJSONを読んで検証する。
--
-- 購読は並列に走らせるので、置き場所の重なる購読があれば`OverlappingWorktrees`を投げる。
-- 一方のcloneが他方のworktreeの中にファイルを作るなどして、互いを壊しかねないためである。
parseConfig :: (MonadThrow m) => Text -> m Config
parseConfig = either (throwM . InvalidConfig) pure . eitherDecodeStrictText >=> ensureDisjoint

-- | 置き場所の重なる購読が無いことを確かめる。
--
-- `/a/./b`や`/a//b`のような綴りの違いは正規化してから比べる。
-- シンボリックリンクは辿らないので、リンクを挟んだ重なりまでは見つけられない。
ensureDisjoint :: (MonadThrow m) => Config -> m Config
ensureDisjoint config =
  maybe (pure config) (throwM . uncurry OverlappingWorktrees) (headMay overlaps)
 where
  entries = itoList (components . worktreeFilePath . (.worktree) <$> config.repositories)
  overlaps =
    [ (one, other)
    | (one, path) <- entries
    , (other, otherPath) <- entries
    , one < other
    , path `isPrefixOf` otherPath || otherPath `isPrefixOf` path
    ]
  components = splitDirectories . normalise
