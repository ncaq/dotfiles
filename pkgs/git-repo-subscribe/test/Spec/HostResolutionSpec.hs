-- | 名前解決を待つ処理のテスト。
module Spec.HostResolutionSpec (tests) where

import GitRepoSubscribe.HostResolution
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "waitForHost" do
  -- 数値のアドレスはDNSへ問い合わせずに解決できるので、ネットワークの無いビルド環境でも確かめられる。
  for_ ["127.0.0.1", "::1"] \host ->
    it (convert host <> "は待たずに解決できる") do
      waitForHost 0 host >>= (`shouldBe` True)
  -- `.invalid`は名前解決できないことが決まっているドメイン。
  it "解決できない名前は時間切れで諦める" do
    waitForHost 0 "unresolvable.invalid" >>= (`shouldBe` False)
