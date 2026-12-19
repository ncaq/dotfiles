-- | 同時に走ると互いの結果を壊す操作を、同時に1つしか走らせないためのロック。
--
-- 同じ`holders.json`へ2つの発行が同時に書くと、後から書いた方が先の割り当てを消す。
-- 同じ鍵束を使うと、先に終わった方が、もう片方がまだ使っているagentを止める。
-- 公開鍵の配布も、GitHubの公開鍵を消してから登録し直すので、2つが重なると互いの登録を消し合う。
-- 同時に使うことはまず無いので、鍵束やファイルや操作ごとには分けずに、ユーザごとに1つのロックにする。
-- 待たずに止まるのも、同時に走っていることに気付かせる方が、黙って待たせるよりよいためである。
--
-- ロックの取り方は`filelock`に任せる。
-- GHCのハンドルを通さずにファイル記述子へ`flock`を掛けるので、
-- 同じプロセスの中で取り合った時も、別のプロセスと取り合った時と同じく、取れなかったと分かる。
module GpgEarendel.Lock
  ( LockError (..)
  , withLock
  , withGlobalLock
  , globalLockPath
  ) where

import Himari
import System.FileLock (SharedExclusive (Exclusive), withTryFileLock)

newtype LockError
  = -- | 他の実行がロックを持っている。値はロックのファイル。
    AlreadyRunning FilePath
  deriving stock (Eq, Show)

instance Exception LockError where
  displayException = \case
    AlreadyRunning path ->
      "他のgpg-earendelが動いている最中です。終わってから実行し直してください: " <> path

-- | ユーザごとに1つのロックのファイル。
--
-- ユーザの状態のディレクトリ(`~/.local/state/gpg-earendel`)に置く。
-- `XDG_RUNTIME_DIR`は`sudo -u`や`su`の後のように無いことがあり、
-- 代わりに`/tmp`へ置くと、全てのユーザで1つのファイルを取り合うことになる。
-- 他のユーザが作ったファイルは開けず、開けても他のユーザの実行に止められる。
-- 置き場所を1つに決めておけば、環境によって別のロックを取ってしまうことも無い。
globalLockPath :: (MonadIO m) => m FilePath
globalLockPath = (</> "lock") <$> getXdgDirectory XdgState "gpg-earendel"

-- | ユーザごとのロックを取っている間だけ`action`を実行する。
withGlobalLock :: (MonadThrow m, MonadUnliftIO m) => m a -> m a
withGlobalLock action = do
  path <- globalLockPath
  createDirectoryIfMissing True (takeDirectory path)
  withLock path action

-- | `path`のファイルのロックを取っている間だけ`action`を実行する。
--
-- 取れなければ待たずに`AlreadyRunning`で止まる。
-- ロックはファイルを閉じると外れるので、途中で止まっても残らない。
-- ファイルそのものは残すが、中身は使わない。
--
-- `action`の中の失敗は、そのまま外へ伝える。
-- ロックを取れなかったことと取り違えないように、取れたかどうかは戻り値で受け取る。
withLock :: (MonadThrow m, MonadUnliftIO m) => FilePath -> m a -> m a
withLock path action =
  withRunInIO (\run -> withTryFileLock path Exclusive (const (run action)))
    >>= maybe (throwM (AlreadyRunning path)) pure
