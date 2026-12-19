-- | 発行する副鍵のアルゴリズムと有効期限の読み方のテスト。
module Spec.SubkeySpec (tests) where

import GpgEarendel.Subkey
import Himari
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "parseAlgorithm" do
    for_ ["rsa4096", "ed25519", "cv25519", "brainpoolP256r1", "default", "future-default"] \name ->
      it (show name <> "を読んで、そのままgpgへ渡す") do
        (algorithmArgument <$> parseAlgorithm name) `shouldBe` Just (convert name)
    -- ハイフンで始まるものは、gpgがオプションとして読んでしまう。
    for_ ["", "rsa 4096", "ed25519,sign", "--yes", "-default", "rsa4096\n"] \name ->
      it (show name <> "は読まない") do
        parseAlgorithm name `shouldBe` Nothing
  describe "parseExpiration" do
    for_
      [ "0"
      , "never"
      , "none"
      , "730"
      , "2y"
      , "18m"
      , "4w"
      , "90d"
      , "seconds=3600"
      , "2028-12-31"
      , "20281231T235959"
      ]
      \expiration ->
        it (show expiration <> "を読んで、そのままgpgへ渡す") do
          (expirationArgument <$> parseExpiration expiration) `shouldBe` Just (convert expiration)
    for_
      ["", "2 y", "2years", "y", "-1", "2028-12", "2028/12/31", "seconds=", "--yes", "2y\n"]
      \expiration ->
        it (show expiration <> "は読まない") do
          parseExpiration expiration `shouldBe` Nothing
  describe "既定値" do
    it "2年で期限の切れるRSA 4096にする" do
      (algorithmArgument defaultAlgorithm, expirationArgument defaultExpiration)
        `shouldBe` ("rsa4096", "2y")
