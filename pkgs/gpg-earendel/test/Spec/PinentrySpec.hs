-- | pinentryとのやり取りのテスト。
--
-- 偽のpinentryを通した受け取りは`Spec.IssueSpec`でも確かめる。
-- 本物のpinentryへの入力は、端末と画面の要るNixOS Test(`nixos-test.nix`)で確かめる。
module Spec.PinentrySpec (tests) where

import Data.List.NonEmpty (NonEmpty (..))
import Fixture (shouldReturn)
import GpgEarendel.Pinentry
import GpgEarendel.Pinentry.Assuan (unescapeData)
import GpgEarendel.Pinentry.Passphrase (unPassphrase)
import GpgEarendel.Pinentry.Terminal (selectTty)
import Himari
import Test.Sandwich

-- | `script`を中身にした、実行できるファイルを書く。
writeProgram :: (MonadIO m) => FilePath -> ByteString -> m ()
writeProgram path script = do
  writeBinaryFile path ("#!/bin/sh\n" <> script)
  permissions <- getPermissions path
  setPermissions path (setOwnerExecutable True permissions)

-- | `GETPIN`に`secret`で応え、他の命令には`OK`を返すだけのpinentry。
answering :: ByteString
answering =
  "echo OK\nwhile read -r line; do case \"$line\" in "
    <> "GETPIN*) echo 'D secret'; echo OK;; *) echo OK;; esac; done\n"

prompt :: Prompt
prompt = Prompt{description = "テスト", errorMessage = Just "誤り"}

-- | `programs`を順に試して受け取ったパスフレーズか、失敗。
received :: (MonadUnliftIO m) => NonEmpty FilePath -> m (Either PinentryError Text)
received programs = try (unPassphrase <$> runSimpleNoLogEnv (askPassphrase programs prompt))

tests :: TopSpec
tests = do
  describe "unescapeData" do
    for_
      [ ("plain", "plain")
      , ("100%25", "100%")
      , ("a%0Ab%0Dc", "a\nb\rc")
      , ("%e3%81%82", "\227\129\130")
      , -- 16進数として読めないパーセントはそのまま残す。
        ("50%", "50%")
      , ("%zz%2", "%zz%2")
      , ("", "")
      ]
      \(escaped, expected) ->
        it (show escaped <> " -> " <> show expected) do
          unescapeData escaped `shouldBe` expected
  describe "selectTty" do
    for_
      [ (True, Just "/dev/pts/3", Just "/dev/pts/1", Just "/dev/pts/3")
      , -- 標準入力がパイプやファイルの時は`GPG_TTY`を使う。
        (False, Just "pipe:[12345]", Just "/dev/pts/1", Just "/dev/pts/1")
      , (False, Just "/home/user/input", Just "/dev/pts/1", Just "/dev/pts/1")
      , -- `/dev`の下にあっても端末ではないものは、標準入力の端末として使わない。
        -- スクリプトやエディタから起動されると、標準入力が`/dev/null`になる。
        (False, Just "/dev/null", Just "/dev/pts/1", Just "/dev/pts/1")
      , (False, Nothing, Just "/dev/pts/1", Just "/dev/pts/1")
      , (True, Just "/dev/pts/3", Nothing, Just "/dev/pts/3")
      , -- 端末なのに名前を引けなかった時も`GPG_TTY`を使う。
        (True, Nothing, Just "/dev/pts/1", Just "/dev/pts/1")
      , (False, Just "/dev/null", Nothing, Nothing)
      , (False, Nothing, Nothing, Nothing)
      ]
      \(stdinIsTerminal, stdinTarget, gpgTty, expected) ->
        it
          ( "標準入力が"
              <> (if stdinIsTerminal then "端末の" else "端末ではない")
              <> show stdinTarget
              <> "で、GPG_TTYが"
              <> show gpgTty
              <> "の時"
          )
          do
            selectTty stdinIsTerminal stdinTarget gpgTty `shouldBe` expected
  describe "askPassphrase" do
    it "パスフレーズを受け取り、Showは中身を出さない" do
      withSystemTempDirectory "gpg-earendel-pinentry-test" \directory -> do
        let program = directory </> "pinentry"
        writeProgram program answering
        passphrase <- runSimpleNoLogEnv (askPassphrase (program :| []) prompt)
        (unPassphrase passphrase, show passphrase) `shouldBe` ("secret", "<passphrase>")
    it "パーセントで書かれたバイト列をUTF-8として読み、読めなければ失敗にする" do
      withSystemTempDirectory "gpg-earendel-pinentry-test" \directory -> do
        let answer value =
              "echo OK\nwhile read -r line; do case \"$line\" in "
                <> ("GETPIN*) echo 'D " <> value <> "'; echo OK;; *) echo OK;; esac; done\n")
            japanese = directory </> "japanese"
            broken = directory </> "broken"
        writeProgram japanese (answer "%E9%8D%B5 100%25")
        writeProgram broken (answer "%FF")
        received (japanese :| []) `shouldReturn` Right "鍵 100%"
        received (broken :| []) `shouldReturn` Left InvalidPassphraseEncoding
    it "起動してすぐに終わるものや、見つからないものは飛ばして、次のものを使う" do
      -- 画面へ繋げないQtのpinentryは、挨拶の前に失敗で終わる。
      withSystemTempDirectory "gpg-earendel-pinentry-test" \directory -> do
        let dying = directory </> "dying"
            missing = directory </> "missing"
            program = directory </> "pinentry"
        writeProgram dying "exit 1\n"
        writeProgram program answering
        received (dying :| [missing, program]) `shouldReturn` Right "secret"
    it "どれも起動できなければ、最後のものを起動できないと伝える" do
      withSystemTempDirectory "gpg-earendel-pinentry-test" \directory -> do
        let dying = directory </> "dying"
            missing = directory </> "missing"
        writeProgram dying "exit 1\n"
        received (missing :| [dying]) `shouldReturn` Left (PinentryUnavailable dying)
    it "起動できた後に失敗したものでは、次のものを試さない" do
      withSystemTempDirectory "gpg-earendel-pinentry-test" \directory -> do
        let cancelling = directory </> "cancelling"
            closing = directory </> "closing"
            program = directory </> "pinentry"
        writeProgram
          cancelling
          ( "echo OK\nwhile read -r line; do case \"$line\" in "
              <> "GETPIN*) echo 'ERR 83886179 cancelled';; *) echo OK;; esac; done\n"
          )
        -- 挨拶をした後、最初の命令に応えずに終わる。
        writeProgram closing "echo OK\nread -r line\nexit 1\n"
        writeProgram program answering
        received (cancelling :| [program]) `shouldReturn` Left InputCancelled
        received (closing :| [program]) `shouldReturn` Left PinentryClosed
