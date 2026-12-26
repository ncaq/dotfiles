-- | 子のnixのプロセスへ渡す設定の調整のテスト。
module Spec.NixConfigSpec (tests) where

import DotfilesCheck.NixConfig (dropTrustedPublicKeys, storeDistrustsClient)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "dropTrustedPublicKeys" do
    it "公開鍵を足す行だけを取り除く" do
      dropTrustedPublicKeys
        ( "extra-substituters = https://cache.example.com/\n"
            <> "extra-trusted-public-keys = cache.example.com-1:AAAA\n"
            <> "max-jobs = 4"
        )
        `shouldBe` "extra-substituters = https://cache.example.com/\nmax-jobs = 4"
    it "公開鍵を置き換える行も取り除く" do
      dropTrustedPublicKeys "trusted-public-keys = cache.example.com-1:AAAA\nmax-jobs = 4"
        `shouldBe` "max-jobs = 4"
    it "字下げや、等号の前に空白の無い行も取り除く" do
      dropTrustedPublicKeys "  extra-trusted-public-keys=cache.example.com-1:AAAA\nmax-jobs = 4"
        `shouldBe` "max-jobs = 4"
    it "名前の一部が同じだけの設定は残す" do
      dropTrustedPublicKeys "extra-trusted-substituters = https://cache.example.com/"
        `shouldBe` "extra-trusted-substituters = https://cache.example.com/"
    it "取り除く行が無ければ、末尾の改行も含めて何も変えない" do
      dropTrustedPublicKeys "# comment\n\nmax-jobs = 4\n" `shouldBe` "# comment\n\nmax-jobs = 4\n"
  describe "storeDistrustsClient" do
    it "信頼していないと答えたストアは、信頼していないと読む" do
      storeDistrustsClient [here|{"trusted": false, "url": "daemon", "version": "2.35.6"}|]
        `shouldBe` Right True
    it "信頼していると答えたストアは、信頼していないとは読まない" do
      storeDistrustsClient [here|{"trusted": true, "url": "daemon", "version": "2.35.6"}|]
        `shouldBe` Right False
    it "信頼しているかを答えないストアは、信頼していないとは読まない" do
      storeDistrustsClient [here|{"url": "https://cache.example.com"}|] `shouldBe` Right False
    it "形の違うJSONは失敗にする" do
      isLeft (storeDistrustsClient "[]") `shouldBe` True
