-- | ユーザIDの優先順位の読み方のテスト。
module Spec.PreferenceSpec (tests) where

import GpgEarendel.Named
import GpgEarendel.Preference
import Himari
import Test.Sandwich
import Text.Megaparsec (parseMaybe)

noPreferences :: Preferences
noPreferences =
  Preferences
    { symmetric = []
    , hash = []
    , compression = []
    , aead = []
    , features = Features{modificationDetection = False, aeadEncryption = False}
    , keyserverNoModify = False
    }

tests :: TopSpec
tests = describe "preferencesField" do
  it "アルゴリズムを優先する順に読み、機能を読む" do
    parseMaybe preferencesField "S9 S7 H10 H8 Z2 Z0 A2,mdc,aead,no-ks-modify"
      `shouldBe` Just
        Preferences
          { symmetric = [symmetricAlgorithm 9, symmetricAlgorithm 7]
          , hash = [hashAlgorithm 10, hashAlgorithm 8]
          , compression = [compressionAlgorithm 2, compressionAlgorithm 0]
          , aead = [aeadAlgorithm 2]
          , features = Features{modificationDetection = True, aeadEncryption = True}
          , keyserverNoModify = True
          }
  it "失効したユーザIDのように、アルゴリズムが空のものを読む" do
    parseMaybe preferencesField ",no-ks-modify"
      `shouldBe` Just noPreferences{keyserverNoModify = True}
  it "空の欄は何も指定していないものとして読む" do
    parseMaybe preferencesField "" `shouldBe` Just noPreferences
  it "アルゴリズムの後ろの空白は読み飛ばす" do
    ((.symmetric) <$> parseMaybe preferencesField "S9 ,mdc") `shouldBe` Just [symmetricAlgorithm 9]
  it "知らない番号には名前を付けない" do
    ((.symmetric) <$> parseMaybe preferencesField "S99")
      `shouldBe` Just [Named{id = 99, name = Nothing}]
  for_
    [ ("知らない種類のアルゴリズムは失敗にする", "X1")
    , ("番号として読めないアルゴリズムは失敗にする", "Sx")
    , ("知らない機能は失敗にする", "S9,v5")
    , ("知っている機能に続く余計な文字は失敗にする", "S9,mdcx")
    , ("空白が2つ続くものは失敗にする", "S9  S8")
    ]
    \(name, text) ->
      it name do
        parseMaybe preferencesField text `shouldBe` Nothing
