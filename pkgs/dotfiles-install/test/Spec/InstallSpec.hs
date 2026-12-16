-- | 環境の種類ごとに、適用の間だけ最新のコミットの情報を注入するかと、
-- 適用のコマンドに渡す環境変数の合成のテスト。
module Spec.InstallSpec (tests) where

import DotfilesInstall.Architecture (Architecture (..))
import DotfilesInstall.Install (installWith, mergeEnvironment)
import DotfilesInstall.LastCommit.Stage (lastCommitFile)
import DotfilesInstall.Platform (Platform (..))
import DotfilesInstall.SwitchCommand (SwitchCommand, switchCommand)
import Fixture
import Himari
import Test.Sandwich

-- | 適用のコマンドを走らせる代わりに、その時にstagingされているファイルと、渡されたコマンドを返す。
observe :: (MonadIO m) => FilePath -> Platform -> m (Text, SwitchCommand)
observe repository =
  quietly
    . installWith
      (\command -> (,command) <$> gitText repository ["diff", "--cached", "--name-only"])
      repository

tests :: TopSpec
tests = do
  describe "installWith" do
    it "NixOSでは適用の間だけ最新のコミットの情報を注入する" do
      withRepository \repository -> do
        let platform = NixOS "host"
        observe repository platform
          >>= (`shouldBe` (convert lastCommitFile, switchCommand platform))
        gitText repository ["status", "--porcelain"] >>= (`shouldBe` "")
        doesPathExist (repository </> lastCommitFile) >>= (`shouldBe` False)
    it "Nix-on-Droidでは注入しない" do
      withRepository \repository ->
        observe repository NixOnDroid >>= (`shouldBe` ("", switchCommand NixOnDroid))
    it "Museでは注入しない" do
      withRepository \repository ->
        observe repository Muse >>= (`shouldBe` ("", switchCommand Muse))
    it "home-managerでは注入しない" do
      withRepository \repository -> do
        let platform = HomeManager X86_64
        observe repository platform >>= (`shouldBe` ("", switchCommand platform))
  describe "mergeEnvironment" do
    it "引き継いだ同じ名前の変数を置き換えて、重複させない" do
      mergeEnvironment [("USER", "root")] [("HOME", "/home/hatch"), ("USER", "hatch")]
        `shouldBe` [("USER", "root"), ("HOME", "/home/hatch")]
    it "引き継いだ変数に無ければ足す" do
      mergeEnvironment [("USER", "root")] [("HOME", "/home/hatch")]
        `shouldBe` [("USER", "root"), ("HOME", "/home/hatch")]
    it "足す変数が無ければ引き継いだものをそのまま渡す" do
      mergeEnvironment [] [("HOME", "/home/hatch"), ("USER", "hatch")]
        `shouldBe` [("HOME", "/home/hatch"), ("USER", "hatch")]
