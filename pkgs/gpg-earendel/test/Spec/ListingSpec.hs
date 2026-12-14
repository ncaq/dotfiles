-- | 鍵の一覧の出力からの証明書の組み立てのテスト。
--
-- 実際のgpgの出力の全体を通すテストは`Spec.GpgSpec`にある。
-- ここではgpgを呼ばずに、出力の一部を手で書いて確かめる。
module Spec.ListingSpec (tests) where

import Data.Text qualified as T
import Fixture (shouldReturn)
import GpgEarendel.Certificate
import GpgEarendel.Colon
import GpgEarendel.Listing
import GpgEarendel.Named
import GpgEarendel.Preference
import Himari
import Test.Sandwich
import Text.Megaparsec (parseMaybe)

-- | ユーザIDが1つで、副鍵の無い証明書の一覧。
listing :: Text
listing =
  T.unlines
    [ "tru::1:1797221766:0:3:1:5"
    , "pub:-:255:22:717AE5C7325F20EC:1577836800:2208556800::-:::cESCA:::::ed25519:::0:"
    , "fpr:::::::::10EB9B2A7EB8A0A1F421B84B717AE5C7325F20EC:"
    , "grp:::::::::EE7A7A148CEF169C164DCEA90DCC3A463F78C5FA:"
    , "uid:-::::1577836800::F2E723F89EE13F7007A48DDACDB395768100ABC3::"
        <> "Test User <test@example.com>::::::::::0:"
    , "sig:!::22:717AE5C7325F20EC:1577836800::::Test User <test@example.com>:13x::"
        <> "10EB9B2A7EB8A0A1F421B84B717AE5C7325F20EC:::10:"
    ]

-- | 引かれないはずのものが引かれた。
newtype UnexpectedLookup
  = -- | 認証の能力の無い鍵か失効した鍵の、SSHの公開鍵を引いた。
    UnexpectedSshKey Text
  deriving stock (Eq, Show)

instance Exception UnexpectedLookup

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

-- | `listing`に、認証の能力を持つ副鍵を1つ足した一覧。
--
-- 主鍵の有効期限は2039-12-27T00:00:00Z。
-- 副鍵の有効期限は引数のUNIX時刻で、空文字なら期限無し。
withAuthSubkey :: Text -> Text
withAuthSubkey subkeyExpires =
  listing
    <> T.unlines
      [ "sub:-:255:22:B3630E320567F75A:1577836800:" <> subkeyExpires <> "::-:::a:::::ed25519::"
      , "fpr:::::::::8033E23FCB1722540F572549B3630E320567F75A:"
      , "grp:::::::::FB2181F9BC4EF9D60356449BD2AFA3A9EC552099:"
      ]

-- | `lookupWith`と同じユーザIDを返し、SSHの公開鍵は決まった1行を返す`Lookup`。
lookupWithSsh :: (MonadThrow m) => [Text] -> Lookup m
lookupWithSsh names = (lookupWith names){sshKey = \_ -> pure "ssh-ed25519 AAAA openpgp:0x0567F75A"}

-- | `--edit-key`の代わりに決まったユーザIDを返し、SSHの公開鍵は引かれないはずの`Lookup`。
lookupWith :: (MonadThrow m) => [Text] -> Lookup m
lookupWith names =
  Lookup
    { userIdDetails = \_ -> pure (details <$> names)
    , sshKey = throwM . UnexpectedSshKey
    }
 where
  details name = UserIdDetails{userId = name, primary = False, preferences = noPreferences}

tests :: TopSpec
tests = do
  describe "signatureClassField" do
    for_
      [ ("13x", Just (0x13, True, Nothing))
      , ("18l", Just (0x18, False, Nothing))
      , ("28x,03", Just (0x28, True, Just 0x03))
      , ("30x,20", Just (0x30, True, Just 0x20))
      , ("1Fx", Just (0x1f, True, Nothing))
      , ("13", Nothing)
      , ("13y", Nothing)
      , ("1x", Nothing)
      , ("28x,3", Nothing)
      , ("28x,", Nothing)
      , ("28x,03,", Nothing)
      , ("", Nothing)
      ]
      \(text, expected) ->
        it (show text <> " -> " <> show expected) do
          parseMaybe signatureClassField text `shouldBe` expected
  describe "userIdFlagsField" do
    for_
      [ ("1,p", Just True)
      , ("1,pr", Just True)
      , ("2,rp", Just True)
      , ("2,r", Just False)
      , ("3,", Just False)
      , ("1", Nothing)
      , ("1,x", Nothing)
      , (",p", Nothing)
      ]
      \(text, expected) ->
        it (show text <> " -> " <> show expected) do
          parseMaybe userIdFlagsField text `shouldBe` expected
  describe "parseUserIdDetails" do
    it "uidの行のエスケープを戻し、主のユーザIDの印と優先順位を読む" do
      parseUserIdDetails
        ( T.unlines
            [ ""
            , "pub:-:255:22:717AE5C7325F20EC:1577836800:2208556800::-:::c"
            , "uid:-::::::::Colon\\x3a Name <colon@example.com>:::S9,mdc:1,p::"
            , "uid:r::::::::Revoked <revoked@example.com>:::,no-ks-modify:2,r::"
            ]
        )
        `shouldReturn` [ UserIdDetails
                           { userId = "Colon: Name <colon@example.com>"
                           , primary = True
                           , preferences =
                               noPreferences
                                 { symmetric = [Named{id = 9, name = Just "AES256"}]
                                 , features =
                                     Features{modificationDetection = True, aeadEncryption = False}
                                 }
                           }
                       , UserIdDetails
                           { userId = "Revoked <revoked@example.com>"
                           , primary = False
                           , preferences = noPreferences{keyserverNoModify = True}
                           }
                       ]
  describe "parseCertificates" do
    it "認証の能力の無い鍵ではSSHの公開鍵を引かない" do
      certificates <- certificatesOf ["Test User <test@example.com>"] listing
      fmap (\c -> (c.primaryKey.fingerprint, c.primaryKey.ssh)) certificates
        `shouldBe` [("10EB9B2A7EB8A0A1F421B84B717AE5C7325F20EC", Nothing)]
    it "失効した認証の鍵ではSSHの公開鍵を引かない" do
      let revokedAuth = T.replace "pub:-:" "pub:r:" (T.replace ":cESCA:" ":caESCA:" listing)
      certificates <- certificatesOf ["Test User <test@example.com>"] revokedAuth
      fmap
        (\c -> (c.primaryKey.capabilities.authenticate, c.primaryKey.revoked, c.primaryKey.ssh))
        certificates
        `shouldBe` [(True, True, Nothing)]
    describe "authorized_keysの行の期限" do
      let authorizedKeysOf text = do
            records <- parseRecords text
            let lookup' = lookupWithSsh ["Test User <test@example.com>"]
            certificates <- parseCertificates lookup' records
            pure [k.authorizedKey | c <- certificates, k <- c.subkeys]
          ssh = "ssh-ed25519 AAAA openpgp:0x0567F75A"
          withExpiry time = "expiry-time=\"" <> time <> "\" " <> ssh
      it "副鍵の期限より主鍵の期限が早ければ主鍵の期限にする" do
        -- 副鍵は2050-01-01T00:00:00Z。
        authorizedKeysOf (withAuthSubkey "2524608000")
          `shouldReturn` [Just (withExpiry "20391227000000Z")]
      it "主鍵の期限より副鍵の期限が早ければ副鍵の期限にする" do
        -- 副鍵は2031-01-21T06:44:21Z。
        authorizedKeysOf (withAuthSubkey "1926744261")
          `shouldReturn` [Just (withExpiry "20310121064421Z")]
      it "主鍵にも副鍵にも期限が無ければexpiry-timeを付けない" do
        let noPrimaryExpiry = T.replace ":1577836800:2208556800:" ":1577836800::"
        authorizedKeysOf (noPrimaryExpiry (withAuthSubkey ""))
          `shouldReturn` [Just ssh]
      it "失効した副鍵には行を作らない" do
        authorizedKeysOf (T.replace "sub:-:" "sub:r:" (withAuthSubkey "2524608000"))
          `shouldReturn` [Nothing]
    it "一覧と--edit-keyでユーザIDが食い違ったら失敗にする" do
      try (certificatesOf ["Other <other@example.com>"] listing)
        `shouldReturn` Left
          ( UserIdMismatch
              "10EB9B2A7EB8A0A1F421B84B717AE5C7325F20EC"
              ["Test User <test@example.com>"]
              ["Other <other@example.com>"]
          )
    for_
      [ ("知らない能力の文字は失敗にする", "cESCA", "cqESCA", 12)
      , ("16進数ではない鍵IDは失敗にする", "717AE5C7325F20EC:1577836800", "717AE5C7325F20EG:1577836800", 5)
      , ("数ではない作成日時は失敗にする", ":1577836800:2208556800:", ":157783680x:2208556800:", 6)
      , ("知らない有効性は失敗にする", "pub:-:", "pub:z:", 2)
      ]
      \(name, original, replacement, n) ->
        it name do
          result <- try (certificatesOf [] (T.replace original replacement listing))
          over _Left (\case InvalidField i r _ -> Just (i, r.kind); _ -> Nothing) result
            `shouldBe` Left (Just (n, "pub"))
    it "写真のユーザIDは読まずに失敗にする" do
      let withPhoto = listing <> "uat:-::::1577836800::ABCD::1 2048::::::::::0:\n"
      result <- try (certificatesOf [] withPhoto)
      over _Left (\case UnexpectedRecord r -> Just r.kind; _ -> Nothing) result
        `shouldBe` Left (Just "uat")
    it "検証に失敗した署名ではエラーの文を署名した人のユーザIDにしない" do
      let failed =
            T.replace
              "sig:!::22:717AE5C7325F20EC:1577836800::::Test User <test@example.com>:"
              "sig:%::22:717AE5C7325F20EC:1577836800::::[Bad signature] :"
              listing
      certificates <- certificatesOf ["Test User <test@example.com>"] failed
      [ (s.check, s.issuerUserId)
        | c <- certificates
        , u <- c.userIds
        , s <- u.signatures
        ]
        `shouldBe` [(CheckError, Nothing)]
    it "grpの行が無ければgrpの行が足りないとして失敗にする" do
      let withoutGrp = T.unlines (filter (not . T.isPrefixOf "grp:") (T.lines listing))
      result <- try (certificatesOf [] withoutGrp)
      over _Left (\case MissingRecord kind r -> Just (kind, r.kind); _ -> Nothing) result
        `shouldBe` Left (Just ("grp", "pub"))
    it "fprの行とgrpの行が無ければfprの行が足りないとして失敗にする" do
      let keyLine l = T.isPrefixOf "fpr:" l || T.isPrefixOf "grp:" l
          withoutFpr = T.unlines (filter (not . keyLine) (T.lines listing))
      result <- try (certificatesOf [] withoutFpr)
      over _Left (\case MissingRecord kind r -> Just (kind, r.kind); _ -> Nothing) result
        `shouldBe` Left (Just ("fpr", "pub"))
    it "fprの行だけが無ければfprの行が足りないとして失敗にする" do
      let withoutFpr = T.unlines (filter (not . T.isPrefixOf "fpr:") (T.lines listing))
      result <- try (certificatesOf [] withoutFpr)
      over _Left (\case MissingRecord kind r -> Just (kind, r.kind); _ -> Nothing) result
        `shouldBe` Left (Just ("fpr", "pub"))
    it "鍵の行とfprの行の間の知らない行はその行を原因にして失敗にする" do
      let rvk = "rvk:::22::::::10EB9B2A7EB8A0A1F421B84B717AE5C7325F20EC:80:\n"
          withRevoker = T.replace "fpr:::" (rvk <> "fpr:::") listing
      result <- try (certificatesOf [] withRevoker)
      over _Left (\case UnexpectedRecord r -> Just r.kind; _ -> Nothing) result
        `shouldBe` Left (Just "rvk")
    it "fprの行とgrpの行の間の知らない行はその行を原因にして失敗にする" do
      let withRevoker = T.replace "grp:::" "rvk:::22::::::ABCD:80:\ngrp:::" listing
      result <- try (certificatesOf [] withRevoker)
      over _Left (\case UnexpectedRecord r -> Just r.kind; _ -> Nothing) result
        `shouldBe` Left (Just "rvk")
 where
  certificatesOf :: (MonadThrow m) => [Text] -> Text -> m [Certificate]
  certificatesOf names text = parseRecords text >>= parseCertificates (lookupWith names)
