-- | 環境の種類ごとの適用のコマンドのテスト。
module Spec.SwitchCommandSpec (tests) where

import DotfilesInstall.Architecture (Architecture (..))
import DotfilesInstall.Platform (Platform (..))
import DotfilesInstall.SwitchCommand
import Himari
import Test.Sandwich

-- | どの適用のコマンドにも付く、flakeの`nixConfig`を受け入れるオプション。
acceptFlakeConfig :: [Text]
acceptFlakeConfig = ["--option", "accept-flake-config", "true"]

tests :: TopSpec
tests = do
  describe "switchCommand" do
    it "NixOSではホスト名の構成をsudo付きのnixos-rebuildで適用する" do
      switchCommand (NixOS "bullet")
        `shouldBe` SwitchCommand
          "sudo"
          (["nixos-rebuild", "switch", "--flake", ".#bullet"] <> acceptFlakeConfig)
          []
    it "Nix-on-Droidではnix-on-droidで適用する" do
      switchCommand NixOnDroid
        `shouldBe` SwitchCommand "nix-on-droid" (["switch", "--flake", "."] <> acceptFlakeConfig) []
    it "MuseではMuseの構成を、USERをrootにして適用する" do
      switchCommand Muse
        `shouldBe` SwitchCommand
          "home-manager"
          (["--flake", ".#muse", "switch"] <> acceptFlakeConfig)
          [("USER", "root")]
    it "x86_64のhome-managerではx86_64の構成を指す" do
      switchCommand (HomeManager X86_64)
        `shouldBe` SwitchCommand
          "home-manager"
          (["--flake", ".#x86_64-linux", "switch"] <> acceptFlakeConfig)
          []
    it "aarch64のhome-managerではaarch64の構成を指す" do
      switchCommand (HomeManager Aarch64)
        `shouldBe` SwitchCommand
          "home-manager"
          (["--flake", ".#aarch64-linux", "switch"] <> acceptFlakeConfig)
          []
  describe "commandLine" do
    it "プログラムと引数を空白で繋ぐ" do
      commandLine (switchCommand NixOnDroid)
        `shouldBe` "nix-on-droid switch --flake . --option accept-flake-config true"
    it "足す環境変数があれば先頭に並べる" do
      commandLine (switchCommand Muse)
        `shouldBe` "USER=root home-manager --flake .#muse switch --option accept-flake-config true"
