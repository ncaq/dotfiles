-- | 操作を同時に1つしか走らせないためのロックのテスト。
module Spec.LockSpec (tests) where

import Fixture (shouldReturn)
import GpgEarendel.Lock
import Himari
import System.IO.Error (alreadyInUseErrorType, isAlreadyInUseError, mkIOError)
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "withLock" do
    it "ロックを持っている間は、同じロックを取れずに止まる" do
      withSystemTempDirectory "gpg-earendel-lock-test" \directory -> do
        let path = directory </> "lock"
        nested <- withLock path (try (withLock path (pure ())))
        nested `shouldBe` Left (AlreadyRunning path)
    it "実行が終わるとロックが外れて、結果を返す" do
      withSystemTempDirectory "gpg-earendel-lock-test" \directory -> do
        let path = directory </> "lock"
        first <- withLock path (pure (1 :: Int))
        second <- withLock path (pure (2 :: Int))
        (first, second) `shouldBe` (1, 2)
    it "実行が失敗してもロックが外れる" do
      withSystemTempDirectory "gpg-earendel-lock-test" \directory -> do
        let path = directory </> "lock"
        failed <- try (withLock path (throwM (AlreadyRunning "inner")))
        failed `shouldBe` (Left (AlreadyRunning "inner") :: Either LockError ())
        withLock path (pure ()) `shouldReturn` ()
    it "実行の中の失敗は、ロックを取れなかったことにせずにそのまま伝える" do
      -- 使用中を表す入出力の失敗も、他の実行があるという失敗に取り違えない。
      withSystemTempDirectory "gpg-earendel-lock-test" \directory -> do
        let path = directory </> "lock"
            busy = mkIOError alreadyInUseErrorType "inner" Nothing (Just "inner")
        failed <- try (withLock path (throwM busy))
        over _Left isAlreadyInUseError failed `shouldBe` (Left True :: Either Bool ())
    it "別のファイルのロックは同時に取れる" do
      withSystemTempDirectory "gpg-earendel-lock-test" \directory -> do
        result <- withLock (directory </> "a") (withLock (directory </> "b") (pure True))
        result `shouldBe` True
