-- | gpgの状態の行の読み方のテスト。
--
-- 入力は、GnuPG 2.4.9が実際に出した行を写したもの。
module Spec.StatusSpec (tests) where

import Data.Text qualified as T
import GpgEarendel.Status
import Himari
import Test.Sandwich

fingerprint :: Text
fingerprint = "4BA8E99522211C15EC63D06D57C7F90FCE514FD6"

tests :: TopSpec
tests = do
  describe "parseStatuses" do
    it "副鍵を足した時の行から、足した鍵のフィンガープリントを読む" do
      parseStatuses
        ( T.unlines
            [ "[GNUPG:] KEY_CONSIDERED 857CA43ED1ECBE3A509D1E8B191E64434FD620CA 0"
            , "[GNUPG:] KEY_CREATED S " <> fingerprint
            ]
        )
        `shouldBe` Just
          [ Other "KEY_CONSIDERED" ["857CA43ED1ECBE3A509D1E8B191E64434FD620CA", "0"]
          , KeyCreated fingerprint
          ]
    it "パスフレーズを誤った時の行から、失敗の場所と番号を読む" do
      -- 引数の無い`KEY_NOT_CREATED`は、キーワードの後ろに空白だけが付く。
      statuses <-
        parseStatuses
          ( T.unlines
              [ "[GNUPG:] ERROR key_generate 67108875"
              , "[GNUPG:] KEY_NOT_CREATED "
              , "[GNUPG:] FAILURE gpg-exit 33554433"
              ]
          )
      statuses
        `shouldBe` [ Failed "key_generate" 67108875
                   , Other "KEY_NOT_CREATED" []
                   , Other "FAILURE" ["gpg-exit", "33554433"]
                   ]
      [errorCode number | Failed _ number <- statuses] `shouldBe` [11]
    it "ハンドルの付いたKEY_CREATEDも読む" do
      parseStatuses ("[GNUPG:] KEY_CREATED B " <> fingerprint <> " handle")
        `shouldBe` Just [KeyCreated fingerprint]
    it "取り込みの行から、何が新しかったかを読む" do
      statuses <-
        parseStatuses
          ( T.unlines
              [ "[GNUPG:] IMPORT_OK 0 " <> fingerprint
              , "[GNUPG:] IMPORT_OK 12 " <> fingerprint
              , "[GNUPG:] IMPORT_RES 2 0 0 0 1 0 1 1 0 0 0 0 0 0 0"
              ]
          )
      statuses
        `shouldBe` [ Imported 0
                   , Imported 12
                   , Other "IMPORT_RES" (T.words "2 0 0 0 1 0 1 1 0 0 0 0 0 0 0")
                   ]
      [importNovelties reason | Imported reason <- statuses]
        `shouldBe` [[], [NewSignatures, NewSubkeys]]
    it "空の出力は空として読む" do
      parseStatuses "" `shouldBe` Just []
    for_
      [ "gpg: Key generation failed: Bad passphrase\n"
      , "[GNUPG:] KEY_CREATED S not-a-fingerprint\n"
      , "[GNUPG:] ERROR key_generate not-a-number\n"
      , "[GNUPG:] IMPORT_OK new " <> fingerprint <> "\n"
      , "[GNUPG:]\n"
      ]
      \input ->
        it (show input <> "は状態の行として読めない") do
          parseStatuses input `shouldBe` Nothing
