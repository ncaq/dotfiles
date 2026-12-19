-- | 鍵束と記録のファイルを書き換える操作を、同時に1つしか走らせないためのロック。
--
-- 同じ`holders.json`へ2つの発行が同時に書くと、後から書いた方が先の割り当てを消す。
-- 同じ鍵束を使うと、先に終わった方が、もう片方がまだ使っているagentを止める。
-- 同時に使うことはまず無いので、鍵束やファイルごとには分けずに、ユーザごとに1つのロックにする。
-- 待たずに止まるのも、同時に走っていることに気付かせる方が、黙って待たせるよりよいためである。
module GpgEarendel.Lock
  ( LockError (..)
  , withLock
  , withGlobalLock
  , globalLockPath
  ) where

import GHC.IO.Handle.Lock (LockMode (ExclusiveLock), hTryLock)
import Himari
import System.IO.Error (isAlreadyInUseError)

newtype LockError
  = -- | 他の実行がロックを持っている。値はロックのファイル。
    AlreadyRunning FilePath
  deriving stock (Eq, Show)

instance Exception LockError where
  displayException = \case
    AlreadyRunning path ->
      "他のgpg-earendelが鍵束を書き換えている最中です。終わってから実行し直してください: " <> path

-- | ユーザごとに1つのロックのファイル。
--
-- ログインしている間だけあればよいので、`XDG_RUNTIME_DIR`に置く。
-- 無い環境では一時ディレクトリに置く。
globalLockPath :: (MonadIO m) => m FilePath
globalLockPath = do
  runtime <- lookupEnv "XDG_RUNTIME_DIR"
  directory <- maybe getTemporaryDirectory pure (mfilter (not . null) runtime)
  pure (directory </> "gpg-earendel.lock")

-- | ユーザごとのロックを取っている間だけ`action`を実行する。
withGlobalLock :: (MonadThrow m, MonadUnliftIO m) => m a -> m a
withGlobalLock action = globalLockPath >>= (`withLock` action)

-- | `path`のファイルのロックを取っている間だけ`action`を実行する。
--
-- 取れなければ待たずに`AlreadyRunning`で止まる。
-- ロックはファイルを閉じると外れるので、途中で止まっても残らない。
-- ファイルそのものは残すが、中身は使わない。
withLock :: (MonadThrow m, MonadUnliftIO m) => FilePath -> m a -> m a
withLock path action =
  -- 同じプロセスの中で既に開いていると、GHCがロックを試す前に開くのを断る。
  handleJust (guard . isAlreadyInUseError) (const (throwM (AlreadyRunning path))) do
    withBinaryFile path AppendMode \lockFile -> do
      locked <- liftIO (hTryLock lockFile ExclusiveLock)
      unless locked (throwM (AlreadyRunning path))
      action
