-- | `holders.json`の読み書きのテスト。
module Spec.HoldersSpec (tests) where

import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Holders
import Himari
import Test.Sandwich

fingerprintA :: Text
fingerprintA = T.replicate 40 "A"

fingerprintB :: Text
fingerprintB = T.replicate 40 "B"

holdersOf :: [(Text, [Text])] -> Holders
holdersOf entries = Holders{holders = Map.fromList [(name, Holder{keys}) | (name, keys) <- entries]}

encoded :: Holders -> [Text]
encoded = T.lines . TE.decodeUtf8Lenient . encodeHolders

tests :: TopSpec
tests = do
  describe "encodeHolders" do
    -- `nix fmt`で整形する前の形なので、1行に収まる配列も畳まれていない。
    it "holderを名前の順に、鍵を書かれた順に、字下げして書き出す" do
      encoded (holdersOf [("b", [fingerprintA]), ("a", [fingerprintB, fingerprintA])])
        `shouldBe` [ "{"
                   , "  \"holders\": {"
                   , "    \"a\": {"
                   , "      \"keys\": ["
                   , "        \"" <> fingerprintB <> "\","
                   , "        \"" <> fingerprintA <> "\""
                   , "      ]"
                   , "    },"
                   , "    \"b\": {"
                   , "      \"keys\": ["
                   , "        \"" <> fingerprintA <> "\""
                   , "      ]"
                   , "    }"
                   , "  }"
                   , "}"
                   ]
  describe "readHolders" do
    it "書き出したものを読み戻せる" do
      let file = holdersOf [("a", [fingerprintA, fingerprintB]), ("b", [fingerprintA])]
      withSystemTempDirectory "gpg-earendel-holders-test" \directory -> do
        let path = directory </> "holders.json"
        writeBinaryFile path (encodeHolders file)
        result <- readHolders path
        result `shouldBe` file
    it "知らないキーがあれば、捨てずに止まる" do
      withSystemTempDirectory "gpg-earendel-holders-test" \directory -> do
        let path = directory </> "holders.json"
        writeBinaryFile path "{ \"holders\": { \"a\": { \"keys\": [], \"note\": \"x\" } } }"
        result <- try (readHolders path)
        over _Left (\case InvalidHolders invalid _ -> invalid) (void result) `shouldBe` Left path
  describe "setKeysとheldFingerprints" do
    it "holderの鍵を置き換え、載っていないholderは足す" do
      let file = setKeys "b" [fingerprintB] (setKeys "a" [fingerprintA] (holdersOf [("a", [])]))
      (keysOf "a" file, keysOf "b" file, keysOf "c" file)
        `shouldBe` (Just [fingerprintA], Just [fingerprintB], Nothing)
      toList (heldFingerprints file) `shouldBe` [fingerprintA, fingerprintB]
