-- | コマンドライン引数の読み方と、書き出す先のテスト。
module Spec.CliSpec (tests) where

import GpgEarendel.Cli (Operation (..), parserInfo)
import GpgEarendel.Export (ExportOptions (..))
import GpgEarendel.Issue (IssueOptions (..))
import GpgEarendel.Json (jsonPath)
import GpgEarendel.Publish (PublishOptions (..))
import GpgEarendel.Publish.Type (defaultServices)
import GpgEarendel.Subkey
import Himari
import Options.Applicative (defaultPrefs, execParserPure, getParseResult)
import Test.Sandwich

parsed :: [String] -> Maybe Operation
parsed = getParseResult . execParserPure defaultPrefs parserInfo

tests :: TopSpec
tests = do
  describe "parserInfo" do
    it "jsonはファイルを1つ受け取る" do
      parsed ["json", "key/ncaq-public-key.asc"] `shouldBe` Just (Json [] "key/ncaq-public-key.asc")
    it "jsonは検証のためのファイルを順に受け取る" do
      parsed ["json", "--verify-with", "a.asc", "key/foo.asc", "--verify-with", "b.asc"]
        `shouldBe` Just (Json ["a.asc", "b.asc"] "key/foo.asc")
    it "issueは既定でRSA 4096の2年の副鍵を発行する" do
      parsed ["issue", "--homedir", "/mnt/usb/.gnupg", "--holder", "bullet", "key/foo.asc"]
        `shouldBe` Just
          ( Issue
              IssueOptions
                { home = "/mnt/usb/.gnupg"
                , holder = "bullet"
                , capabilities = []
                , withEncrypt = False
                , createHolder = False
                , adopt = []
                , algorithm = defaultAlgorithm
                , expiration = defaultExpiration
                , output = Nothing
                , pinentry = Nothing
                , verifiers = []
                , holdersFile = Nothing
                , publicKey = "key/foo.asc"
                }
          )
    it "issueは能力と割り当てる鍵を繰り返して受け取る" do
      parsed
        [ "issue"
        , "--homedir"
        , "home"
        , "--holder"
        , "new"
        , "--capability"
        , "sign"
        , "--capability"
        , "auth"
        , "--with-encrypt"
        , "--create-holder"
        , "--adopt"
        , "AAAA"
        , "--adopt"
        , "BBBB"
        , "--algorithm"
        , "ed25519"
        , "--expire"
        , "1y"
        , "--output"
        , "secret.asc"
        , "--verify-with"
        , "a.asc"
        , "--verify-with"
        , "b.asc"
        , "--pinentry"
        , "pinentry-curses"
        , "--holders"
        , "other/holders.json"
        , "key/foo.asc"
        ]
        `shouldBe` Just
          ( Issue
              IssueOptions
                { home = "home"
                , holder = "new"
                , capabilities = [Sign, Authenticate]
                , withEncrypt = True
                , createHolder = True
                , adopt = ["AAAA", "BBBB"]
                , -- 読めなければ既定値になり、既定値とは違う値を渡しているので食い違う。
                  algorithm = fromMaybe defaultAlgorithm (parseAlgorithm "ed25519")
                , expiration = fromMaybe defaultExpiration (parseExpiration "1y")
                , output = Just "secret.asc"
                , pinentry = Just "pinentry-curses"
                , verifiers = ["a.asc", "b.asc"]
                , holdersFile = Just "other/holders.json"
                , publicKey = "key/foo.asc"
                }
          )
    it "exportは書き出す先を必ず受け取る" do
      parsed
        ["export", "--homedir", "home", "--holder", "new", "--output", "secret.asc", "key/foo.asc"]
        `shouldBe` Just
          ( Export
              ExportOptions
                { home = "home"
                , holder = "new"
                , output = "secret.asc"
                , pinentry = Nothing
                , holdersFile = Nothing
                , publicKey = "key/foo.asc"
                }
          )
    it "publishは宣言のファイルだけを受け取り、送り先も証明書も選ばせない" do
      parsed ["publish", "key/certificates.json"]
        `shouldBe` Just
          ( Publish
              PublishOptions
                { dryRun = False
                , services = defaultServices
                , declaration = "key/certificates.json"
                }
          )
      parsed ["publish", "--dry-run", "key/certificates.json"]
        `shouldBe` Just
          ( Publish
              PublishOptions
                { dryRun = True
                , services = defaultServices
                , declaration = "key/certificates.json"
                }
          )
    for_
      [ []
      , ["publish"]
      , ["publish", "--destination", "github", "key/certificates.json"]
      , ["publish", "--certificate", "ncaq", "key/certificates.json"]
      , ["json"]
      , ["json", "a.asc", "b.asc"]
      , ["generate"]
      , ["issue", "--holder", "bullet", "key/foo.asc"]
      , ["issue", "--homedir", "home", "key/foo.asc"]
      , ["issue", "--homedir", "home", "--holder", "new", "--capability", "encrypt", "key/foo.asc"]
      , ["export", "--homedir", "home", "--holder", "bullet", "key/foo.asc"]
      ]
      \argv ->
        it ("引数が" <> show argv <> "なら受け付けない") do
          parsed argv `shouldBe` Nothing
  describe "jsonPath" do
    for_
      [ ("key/ncaq-public-key.asc", Just "key/ncaq-public-key.json")
      , ("key/ncaq-public-key.gpg", Just "key/ncaq-public-key.json")
      , ("public-key", Just "public-key.json")
      , ("key/ncaq-public-key.json", Nothing)
      ]
      \(path, expected) ->
        it (show path <> " -> " <> show expected) do
          jsonPath path `shouldBe` expected
