-- | 消すキーの選び方のテスト。
module Spec.RetentionSpec (tests) where

import GarageSetup.AccessKey (AccessKeyId (..))
import GarageSetup.KeyName (KeyName)
import GarageSetup.Retention (KeySummary (..), staleKeys)
import Himari
import Test.Sandwich

name :: KeyName
name = "garage-setup/niks3-public"

-- | 名前が一致して、決まった秒に作られたキー。
madeAt :: AccessKeyId -> Int -> KeySummary
madeAt accessKeyId second =
  KeySummary
    { accessKeyId
    , name
    , created = Just (posixSecondsToUTCTime (fromIntegral second))
    }

tests :: TopSpec
tests = describe "staleKeys" do
  it "今作ったキーと1つ前のキーを残して、それより古いキーを返す" do
    staleKeys
      name
      "GKcurrent"
      [madeAt "GKold" 100, madeAt "GKcurrent" 400, madeAt "GKprevious" 300, madeAt "GKolder" 50]
      `shouldBe` ["GKold", "GKolder"]
  it "今作ったキーは、作成日時が最も古く見えても残す" do
    -- 時計のずれなどで今作ったキーが古く見えても、サービスへ渡したキーを消してはいけない。
    staleKeys name "GKcurrent" [madeAt "GKcurrent" 1, madeAt "GKa" 300, madeAt "GKb" 200]
      `shouldBe` ["GKb"]
  it "名前が違うキーは消さない" do
    staleKeys
      name
      "GKcurrent"
      [ madeAt "GKcurrent" 400
      , madeAt "GKprevious" 300
      , (madeAt "GKlegacy" 100){name = "niks3-public"}
      , (madeAt "GKother" 100){name = "garage-setup/forgejo"}
      ]
      `shouldBe` []
  it "作成日時の無いキーは最も古いものとして消す" do
    staleKeys
      name
      "GKcurrent"
      [(madeAt "GKunknown" 0){created = Nothing}, madeAt "GKprevious" 300, madeAt "GKcurrent" 400]
      `shouldBe` ["GKunknown"]
  it "キーが少なければ何も消さない" do
    staleKeys name "GKcurrent" [madeAt "GKcurrent" 400] `shouldBe` []
  it "ListKeysの応答を読める" do
    eitherDecode
      ( encode
          [aesonQQ|[
            {
              "id": "GKa",
              "name": "garage-setup/niks3-public",
              "created": "2026-12-12T10:20:30.123Z",
              "expiration": null,
              "expired": false
            },
            {
              "id": "GKb",
              "name": "garage-setup/niks3-public",
              "created": null,
              "expiration": null,
              "expired": true
            }
          ]|]
      )
      `shouldBe` Right
        [ KeySummary
            { accessKeyId = "GKa"
            , name
            , created = Just (posixSecondsToUTCTime 1797070830.123)
            }
        , KeySummary{accessKeyId = "GKb", name, created = Nothing}
        ]
