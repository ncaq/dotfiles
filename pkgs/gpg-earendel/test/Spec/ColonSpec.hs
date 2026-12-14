-- | gpgの`--with-colons`の出力の分け方と、共通のパーサのテスト。
module Spec.ColonSpec (tests) where

import Fixture (shouldReturn)
import GpgEarendel.Colon
import GpgEarendel.Parser
import Himari
import Test.Sandwich
import Text.Megaparsec (ErrorFancy (..), ParseError (..), bundleErrors, parseMaybe, runParser)

tests :: TopSpec
tests = do
  describe "parseRecords" do
    it "行の種類と欄に分けて、空行を読み飛ばす" do
      parseRecords "\n\npub:-:255\nfpr:::::::::ABCD:\n"
        `shouldReturn` [ Record{kind = "pub", fields = ["-", "255"]}
                       , Record{kind = "fpr", fields = ["", "", "", "", "", "", "", "", "ABCD", ""]}
                       ]
    it "最後の行の改行が無くても読む" do
      parseRecords "pub:-\r\nfpr:x" `shouldReturn` [Record "pub" ["-"], Record "fpr" ["x"]]
    it "行の種類の無い行は失敗にする" do
      result <- try (parseRecords "pub:-\n:x\n")
      over _Left (\case InvalidOutput _ -> True; _ -> False) result `shouldBe` Left True
  describe "field" do
    let record = Record{kind = "pub", fields = ["-", "255"]}
    it "1番目の欄は行の種類" do
      field 1 record `shouldBe` "pub"
    it "2番目以降の欄を数える" do
      field 3 record `shouldBe` "255"
    it "省かれた末尾の欄は空にする" do
      field 12 record `shouldBe` ""
  describe "parseField" do
    let record = Record{kind = "pub", fields = ["-", "25x"]}
    it "欄の全体を読めなければ、欄の番号と行を付けて失敗にする" do
      result <- liftIO (try (parseField hexByte 3 record :: IO Int))
      over _Left (\case InvalidField n r _ -> Just (n, r); _ -> Nothing) result
        `shouldBe` Left (Just (3, record))
  describe "escapedText" do
    for_
      [ ("エスケープの無い文字列はそのまま", "ncaq <ncaq@ncaq.net>", "ncaq <ncaq@ncaq.net>")
      , ("16進数のエスケープを戻す", "Colon\\x3a Name (a\\x5cb)", "Colon: Name (a\\b)")
      , ("改行のエスケープを戻す", "reason\\x3a retired\\nsecond line", "reason: retired\nsecond line")
      , ("バックスラッシュの重ね書きを戻す", "a\\\\b", "a\\b")
      , ("UTF-8はそのまま", "副鍵の端末ごとの分離をやめたため。", "副鍵の端末ごとの分離をやめたため。")
      , ("UTF-8をバイトごとにエスケープしたものを戻す", "\\xe9\\x8d\\xb5", "鍵")
      , ("空の欄は空文字列", "", "")
      ]
      \(name, escaped, expected) ->
        it name do
          parseMaybe escapedText escaped `shouldBe` Just expected
    it "知らないエスケープは失敗にする" do
      parseMaybe escapedText "a\\qb" `shouldBe` Nothing
    it "16進数が2桁無いエスケープは失敗にする" do
      parseMaybe escapedText "a\\x3" `shouldBe` Nothing
    it "戻すとUTF-8として読めないものは失敗にする" do
      over
        _Left
        ( \bundle ->
            [e | FancyError _ fancy <- toList (bundleErrors bundle), ErrorCustom e <- toList fancy]
        )
        (runParser escapedText "" "\\xff")
        `shouldBe` Left [InvalidUtf8 "\xff"]
