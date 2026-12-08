-- | rootで走らせないと確かめられないテストのための、引数と前提の確認。
--
-- 他の所有者の権限へ落とす場面や、別のデバイスをマウントする場面は、rootでないと作れない。
-- 手元の`cabal test`やNixのビルドは一般ユーザとして走るので、そこでは保留にする。
--
-- `nixos-test.nix`はコンテナの中でrootとしてテストを走らせて、`--require-root`を付ける。
-- 付けた時にrootでなければ、保留ではなく失敗にする。
-- 環境を用意したつもりで用意できていない時に、何も確かめないまま通るのを避ける。
module Privilege
  ( TestOptions (..)
  , chownTree
  , ordinaryUser
  , procAsOrdinaryUser
  , testOptionsParser
  , unlistedUser
  , withPrivilegedRoot
  ) where

import Fixture (listTree, withRoot)
import Himari
import Options.Applicative (Parser, help, long, switch)
import System.Posix.Files (setSymbolicLinkOwnerAndGroup)
import System.Posix.Types (UserID)
import System.Posix.User (getEffectiveUserID)
import Test.Sandwich

-- | テストの実行ファイルが独自に受け取る引数。
newtype TestOptions = TestOptions
  { requireRoot :: Bool
  -- ^ rootでないと確かめられないテストを、保留にせずに必ず走らせる。
  }

testOptionsParser :: Parser TestOptions
testOptionsParser =
  TestOptions
    <$> switch
      ( long "require-root"
          <> help "Fail instead of marking as pending when a test that needs root runs without it"
      )

-- | rootとして走っている時だけ、一時ディレクトリを作って実行する。
-- rootでないと確かめられないテストに、`withRoot`の代わりに使う。
--
-- 名前の後ろの`Root`は`withRoot`と同じく一時ディレクトリのことで、ユーザのrootではない。
withPrivilegedRoot
  :: (HasCommandLineOptions context TestOptions, MonadReader context m, MonadUnliftIO m)
  => (FilePath -> m a) -> m a
withPrivilegedRoot action = do
  effective <- liftIO getEffectiveUserID
  unless (effective == 0) do
    options :: TestOptions <- getUserCommandLineOptions
    if options.requireRoot
      then expectationFailure "--require-rootが付いていますが、rootとして走っていません"
      else pendingWith "rootとして走らせた時だけ確かめます"
  withRoot action

-- | ディレクトリの下にあるものを持つ一般ユーザとして、コマンドを起動する設定を作る。
-- rootだと成り立たないテストに使う。
--
-- rootはディレクトリの権限に関わらず書き込めるので、権限で拒まれることを確かめられない。
-- rootとして走っている時は、ディレクトリの下を一般ユーザのものにして、`setpriv`を挟んで権限を落とす。
-- 一般ユーザとして走っている時は、そのまま起動する。
--
-- テストのプロセスの中ではuidを変えない。
-- uidはプロセスの全てのスレッドで変わるので、並列に走る他のテストまで落とした権限で走ってしまう。
-- `TrashEmptyStray.Owner`が`setpriv`に任せているのと同じ理由である。
procAsOrdinaryUser :: (MonadIO m) => FilePath -> FilePath -> [String] -> m (ProcessConfig () () ())
procAsOrdinaryUser top command arguments = do
  effective <- liftIO getEffectiveUserID
  if effective == 0
    then do
      chownTree ordinaryUser top
      pure . proc "setpriv" $
        [ "--reuid=" <> show ordinaryUser
        , "--regid=" <> show nogroup
        , "--clear-groups"
        , "--"
        , command
        ]
          <> arguments
    else pure (proc command arguments)
 where
  nogroup = 65534 :: Int

-- | ゴミ箱の所有者にする一般ユーザのuid。
--
-- `nixos-test.nix`がこのuidのユーザを用意するので、主グループを引ける。
ordinaryUser :: UserID
ordinaryUser = 1000

-- | ユーザの一覧に無いuid。主グループを引けない所有者にする。
unlistedUser :: UserID
unlistedUser = 4242

-- | ディレクトリと、その下にある全てのものの所有者を変える。
-- シンボリックリンクは辿らずに、リンク自体の所有者を変える。
chownTree :: (MonadIO m) => UserID -> FilePath -> m ()
chownTree owner top = do
  below <- listTree top
  for_ (top : fmap (top </>) below) \path ->
    liftIO (setSymbolicLinkOwnerAndGroup path owner (-1))
