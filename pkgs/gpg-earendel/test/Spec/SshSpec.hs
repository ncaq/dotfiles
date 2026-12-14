-- | `--export-ssh-key`の出力の読み方のテスト。
module Spec.SshSpec (tests) where

import Fixture (shouldReturn)
import GpgEarendel.Ssh
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "parseSshKey" do
  let line = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF+/= openpgp:0x6A6E5D0A"
  it "末尾の改行を除いた1行を返す" do
    parseSshKey (line <> "\n") `shouldReturn` line
  it "コメントが無くても読む" do
    parseSshKey "ssh-ed25519 AAAA\n" `shouldReturn` "ssh-ed25519 AAAA"
  for_
    [ ("改行で終わらないものは失敗にする", line)
    , ("2行あるものは失敗にする", line <> "\n" <> line <> "\n")
    , ("鍵の無いものは失敗にする", "ssh-ed25519\n")
    , ("Base64ではない鍵は失敗にする", "ssh-ed25519 AA!A\n")
    ]
    \(name, text) ->
      it name do
        result <- try (parseSshKey text)
        over _Left (\(InvalidSshKey _) -> ()) result `shouldBe` Left ()
