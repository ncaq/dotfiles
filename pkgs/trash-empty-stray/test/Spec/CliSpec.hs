-- | 引数の解釈から終了までのテスト。
--
-- `sweep`はゴミ箱ごとに実行ファイル自身を`clean-here`として起動するので、
-- PATHにある、ビルドした`trash-empty-stray`を使う。
-- cabalで動かす時は`build-tool-depends`に書いたものがPATHへ入る。
-- Nixのビルドではそれが入らないので、`package.nix`の`preCheck`がPATHへ足している。
--
-- 他の所有者の権限へ落とす場面は、rootとして走らせた時だけ確かめる。
-- 保留になる条件は`Privilege`に書いてある。
module Spec.CliSpec (tests) where

import Data.Text.IO.Utf8 (readFile)
import Fixture (Age (..), listTree, putEntry, putTrashInfo, runQuiet, withRoot)
import Himari hiding (readFile)
import Privilege
  ( TestOptions
  , chownTree
  , ordinaryUser
  , procAsOrdinaryUser
  , unlistedUser
  , withPrivilegedRoot
  )
import System.Posix.Files (createSymbolicLink, setFileMode)
import Test.Sandwich
import TrashEmptyStray.Cli (runWith)

-- | ビルドした実行ファイルを`clean-here`の起動に使って、ログを出さずに実行する。
runBuilt :: (MonadIO m) => [String] -> m ()
runBuilt = runQuiet . runWith "trash-empty-stray"

-- | 一般ユーザのゴミ箱に、期限切れのエントリを2つ置く。
--
-- `old`は所有者が消せる。
-- `guarded`はrootのディレクトリで、中の`kept`はrootにしか消せない。
-- `info`と`files`は一般ユーザの本物のディレクトリなので、掃除の前の確認は通る。
putGuarded :: (MonadIO m) => FilePath -> m ()
putGuarded trashDir = do
  putEntry trashDir "old" Expired
  chownTree ordinaryUser (takeDirectory trashDir)
  createDirectoryIfMissing True (trashDir </> "files/guarded")
  writeBinaryFile (trashDir </> "files/guarded/kept") ""
  putTrashInfo trashDir "guarded" Expired

-- | `putGuarded`のゴミ箱を掃除すると、所有者が消せるものだけが消えることを確かめる。
-- rootのまま掃除していれば`kept`も消える。
sweepsOnlyWhatOwnerCanRemove
  :: (HasCommandLineOptions context TestOptions, MonadReader context m, MonadUnliftIO m)
  => FilePath -> m ()
sweepsOnlyWhatOwnerCanRemove trashDirName = do
  withPrivilegedRoot \root -> do
    let trashDir = root </> "home" </> trashDirName
    putGuarded trashDir
    runBuilt ["sweep", "--days", "7", root]
    doesFileExist (trashDir </> "files/old") >>= (`shouldBe` False)
    doesFileExist (trashDir </> "files/guarded/kept") >>= (`shouldBe` True)

tests :: TopSpecWithOptions' TestOptions
tests = describe "runWith" do
  describe "rootとして動かす時" do
    it "一般ユーザのゴミ箱は所有者の権限で掃除して、rootにしか消せない中身を残す" do
      sweepsOnlyWhatOwnerCanRemove ".Trash-1000"
    it "名前のuidがrootでも、所有者の権限で掃除する" do
      sweepsOnlyWhatOwnerCanRemove ".Trash-0"
    it "一般ユーザのfilesがrootしか書けない場所へのリンクなら、リンクの先を残す" do
      withPrivilegedRoot \root -> do
        let trashDir = root </> "home/.Trash-1000"
        createDirectoryIfMissing True (root </> "victim")
        writeBinaryFile (root </> "victim/keep") ""
        createDirectoryIfMissing True trashDir
        liftIO (createSymbolicLink (root </> "victim") (trashDir </> "files"))
        chownTree ordinaryUser (root </> "home")
        runBuilt ["sweep", "--days", "7", root]
        doesFileExist (root </> "victim/keep") >>= (`shouldBe` True)
    -- `sudo trash`でできるゴミ箱である。
    it "一般ユーザのディレクトリにあるrootのゴミ箱を掃除する" do
      withPrivilegedRoot \root -> do
        createDirectoryIfMissing True (root </> "home")
        chownTree ordinaryUser (root </> "home")
        putEntry (root </> "home/.Trash-0") "old" Expired
        runBuilt ["sweep", "--days", "7", root]
        listTree root >>= (`shouldBe` ["home"])
    -- 消したユーザや、他のホストから持ってきたデータの所有者が当たる。
    -- 主グループを引けない時の扱いが壊れると、そのゴミ箱ごとに毎日失敗し続ける。
    it "ユーザの一覧に無いuidが所有するゴミ箱を掃除する" do
      withPrivilegedRoot \root -> do
        let trashDir = root </> "mnt/.Trash-4242"
        putEntry trashDir "old" Expired
        chownTree unlistedUser trashDir
        runBuilt ["sweep", "--days", "7", root]
        -- 親はrootの所有なので、空になったゴミ箱自体は残る。
        listTree root >>= (`shouldBe` ["mnt", "mnt/.Trash-4242"])
  it "起点の下の全てのゴミ箱から期限切れを消して、空になったゴミ箱を消す" do
    withRoot \root -> do
      putEntry (root </> "a/.Trash-1000") "old" Expired
      putEntry (root </> "b/c/.Trash-1000") "old" Expired
      putEntry (root </> "b/c/.Trash-1000") "new" Fresh
      runBuilt ["sweep", "--days", "7", root]
      listTree root
        >>= ( `shouldBe`
                [ "a"
                , "b"
                , "b/c"
                , "b/c/.Trash-1000"
                , "b/c/.Trash-1000/files"
                , "b/c/.Trash-1000/files/new"
                , "b/c/.Trash-1000/info"
                , "b/c/.Trash-1000/info/new.trashinfo"
                ]
            )
  it "掃除できないゴミ箱があっても残りを掃除して、1で終わる" do
    withRoot \root -> do
      -- `.trashinfo`がファイルではなくディレクトリなので、`trash-empty`が読めずに失敗する。
      createDirectoryIfMissing True (root </> "a/.Trash-1000/info/broken.trashinfo")
      putEntry (root </> "b/.Trash-1000") "old" Expired
      try (runBuilt ["sweep", "--days", "7", root]) >>= (`shouldBe` Left (ExitFailure 1))
      listTree root
        >>= ( `shouldBe`
                [ "a"
                , "a/.Trash-1000"
                , "a/.Trash-1000/info"
                , "a/.Trash-1000/info/broken.trashinfo"
                , "b"
                ]
            )
  it "ゴミ箱がシンボリックリンクなら掃除しない" do
    withRoot \root -> do
      putEntry (root </> "outside/.Trash-1000") "old" Expired
      createDirectoryIfMissing True (root </> "inside")
      liftIO (createSymbolicLink (root </> "outside/.Trash-1000") (root </> "inside/.Trash-1000"))
      runBuilt ["sweep", "--days", "7", root </> "inside"]
      doesFileExist (root </> "outside/.Trash-1000/files/old") >>= (`shouldBe` True)
  -- マウントポイントの直下のように親がrootの場所では、空になったゴミ箱自体を消せないのが正常である。
  -- 警告にすると、そのゴミ箱が空である限り毎日同じ警告が出続ける。
  it "clean-hereは、親に書き込めなければ、空になったゴミ箱を残して警告も出さない" do
    withRoot \root -> withSystemTempFile "trash-empty-stray-test-log" \logPath logHandle -> do
      let
        parent = root </> "locked"
        trashDir = parent </> ".Trash-1000"
      putEntry trashDir "old" Expired
      -- 所有者を変えた後で、所有者にも書き込めないようにする。
      cleanHere <-
        procAsOrdinaryUser
          root
          "trash-empty-stray"
          ["clean-here", "--days", "7", "--self", trashDir]
      -- 一時ディレクトリを片付けられるように、確かめた後で書き込めるように戻す。
      code <-
        bracket_ (liftIO (setFileMode parent 0o555)) (liftIO (setFileMode parent 0o755))
          . runProcess
          . setWorkingDir trashDir
          . setStdout (useHandleOpen logHandle)
          . setStderr (useHandleOpen logHandle)
          $ cleanHere
      hClose logHandle
      code `shouldBe` ExitSuccess
      -- 別のプロセスのログのレベルは、出力の文字列からしか分からない。
      -- ロガーの書式には頼らずに、`TrashEmptyStray.Clean`の`removeIfEmpty`が、
      -- 消せなかった理由で分けて出すメッセージのどちらが出たかで見る。
      -- 権限が無い時のメッセージは警告にしない側で、それ以外の理由のメッセージは警告にする側である。
      logs <- liftIO (readFile logPath)
      logs `textShouldContain` "親に書き込めないので残します"
      logs `textShouldNotContain` "を消せませんでした"
      listTree root >>= (`shouldBe` ["locked", "locked/.Trash-1000"])
  it "日数の指定が無ければ1で終わる" do
    try (runBuilt ["sweep", "/nonexistent"]) >>= (`shouldBe` Left (ExitFailure 1))
