-- | 操作を同時に1つしか走らせないためのロックのテスト。
module Spec.LockSpec (tests) where

import Fixture (shouldReturn)
import GpgEarendel.Lock
import Himari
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
    it "別のファイルのロックは同時に取れる" do
      withSystemTempDirectory "gpg-earendel-lock-test" \directory -> do
        result <- withLock (directory </> "a") (withLock (directory </> "b") (pure True))
        result `shouldBe` True
