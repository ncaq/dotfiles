-- | テストで使う偽のゴミ箱と、ログを出さない実行。
module Fixture
  ( Age (..)
  , putEntry
  , putTrashInfo
  , listTree
  , runCapturingWarnings
  , runQuiet
  , withRoot
  ) where

import Data.List (sort)
import Data.Text.IO.Utf8 (writeFile)
import Himari hiding (writeFile)
import System.Posix.Files (setFileMode)

-- | エントリを捨てた時期。
data Age
  = -- | どんな保持日数でも期限切れになる昔。
    Expired
  | -- | どんな保持日数でも期限切れにならない先。
    Fresh
  deriving stock (Eq, Show)

-- | ゴミ箱へ、`trash-put`が作るのと同じ形でエントリを1つ置く。
putEntry :: (MonadIO m) => FilePath -> FilePath -> Age -> m ()
putEntry trashDir name age = do
  createDirectoryIfMissing True (trashDir </> "info")
  createDirectoryIfMissing True (trashDir </> "files")
  liftIO (writeFile (trashDir </> "files" </> name) "content\n")
  putTrashInfo trashDir name age

-- | ゴミ箱へ、エントリを捨てた時期の記録だけを置く。
-- `files`の中身を自分で作る時に使う。`info`は先に作っておく。
putTrashInfo :: (MonadIO m) => FilePath -> FilePath -> Age -> m ()
putTrashInfo trashDir name age =
  liftIO
    ( writeFile
        (trashDir </> "info" </> name <> ".trashinfo")
        ("[Trash Info]\nPath=" <> convert name <> "\nDeletionDate=" <> deletionDate <> "\n")
    )
 where
  deletionDate = case age of
    Expired -> "2000-01-01T00:00:00"
    Fresh -> "2999-01-01T00:00:00"

-- | ディレクトリの下にある全てのパスを、起点からの相対パスの順で返す。
listTree :: (MonadIO m) => FilePath -> m [FilePath]
listTree root = sort <$> go ""
 where
  go relative = do
    names <- listDirectory (root </> relative)
    concat <$> for names \name -> do
      let path = relative </> name
      isRealDirectory <-
        (&&) <$> doesDirectoryExist (root </> path) <*> (not <$> pathIsSymbolicLink (root </> path))
      (path :) <$> if isRealDirectory then go path else pure []

-- | ログを端末へ出さずに実行する。
runQuiet :: (MonadIO m) => Himari SimpleEnv a -> m a
runQuiet = runSimpleEnvWith (\_ _ _ _ -> pure ())

-- | ログを端末へ出さずに実行して、警告以上のログを結果と共に返す。
runCapturingWarnings :: (MonadIO m) => Himari SimpleEnv a -> m (a, [Text])
runCapturingWarnings action = do
  logs <- newIORef []
  result <-
    runSimpleEnvWith
      ( \_ _ level message ->
          when (level >= LevelWarn) (modifyIORef' logs (<> [convert (fromLogStr message)]))
      )
      action
  (result,) <$> readIORef logs

-- | 一時ディレクトリを作って実行する。
--
-- 一時ディレクトリは作った者にしか入れない権限でできるので、誰でも入れるようにする。
-- rootとして走らせるテストでは、権限を落とした先のユーザが中のゴミ箱まで辿る。
withRoot :: (MonadUnliftIO m) => (FilePath -> m a) -> m a
withRoot action =
  withSystemTempDirectory "trash-empty-stray-test" \root -> do
    liftIO (setFileMode root 0o755)
    action root
