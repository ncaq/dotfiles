-- | テストに共通する道具。
--
-- 使い捨ての鍵は、一時的なGNUPGHOMEでgpgに作らせる。
-- 本物の鍵束は触らない。
-- 鍵の素材は毎回変わるので、テストは出力の全体ではなく性質を確かめる。
module Fixture
  ( Generated (..)
  , FixtureError (..)
  , generateKeyring
  , shouldReturn
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Colon (Record (..), field, parseRecords)
import Himari
import System.Process.Typed qualified as Process
import Test.Sandwich (shouldBe)

-- | 実行した結果を期待する値と比べる。
--
-- sandwichには無いので足す。
shouldReturn :: (Eq a, HasCallStack, MonadIO m, Show a) => m a -> a -> m ()
shouldReturn action expected = action >>= (`shouldBe` expected)

infix 1 `shouldReturn`

-- | 作った鍵を書き出したファイルと、証明書ごとの主鍵のフィンガープリント。
data Generated = Generated
  { file :: FilePath
  -- ^ `first`と`second`を書き出したファイル。
  , first :: Text
  -- ^ ed25519の証明書。
  , second :: Text
  -- ^ RSAの証明書。
  , certifiedFile :: FilePath
  -- ^ `certified`だけを書き出したファイル。
  , certified :: Text
  -- ^ `first`の主鍵がユーザIDを証明した、別の証明書。
  }
  deriving stock (Eq, Show)

-- | テスト鍵を作る途中の失敗。
newtype FixtureError
  = -- | 作ったはずの鍵のフィンガープリントが一覧に無い。
    FingerprintNotFound String
  deriving stock (Eq, Show)

instance Exception FixtureError

-- | 様々な状態を持つ鍵を`home`をGNUPGHOMEとして作り、公開鍵をその下のファイルへ書き出す。
--
-- 1つ目の証明書は、主鍵とユーザIDと期限切れの副鍵を、固定した過去の時刻で作る。
--
-- - コロンとバックスラッシュを含むユーザIDと、失効したユーザID
-- - 暗号、署名、認証、署名と認証を兼ねる副鍵
-- - 2020年1月1日に1年の期限で作って、期限切れになった署名の副鍵
-- - コロンと改行を含む理由で失効した認証の副鍵
--
-- 2つ目の証明書は、有効期限の無いRSAの主鍵と署名の副鍵を持つ。
--
-- 3つ目の証明書は、1つ目の主鍵がユーザIDを証明したもので、別のファイルに1つだけ書き出す。
-- 別の主鍵で証明した鍵を、その主鍵の公開鍵と分けて置く場合を再現する。
--
-- `home`は空の、本人しか読めないディレクトリにする。
-- 鍵の生成にはgpg-agentが要るので起動させ、終わったら止める。
generateKeyring :: (MonadThrow m, MonadUnliftIO m) => FilePath -> m Generated
generateKeyring home = do
  let file = home </> "keyring.asc"
  environment <- getEnvironment
  let base = ["--homedir", home, "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]
      gpgWith input args =
        readProcess_
          ( proc "gpg" (base <> args)
              & Process.setEnv (("LC_ALL", "C.UTF-8") : filter ((/= "LC_ALL") . fst) environment)
              & setStdin (byteStringInput input)
          )
      gpg = gpgWith ""
      past = ["--faked-system-time", "20200101T000000!"]
      fingerprintOf userId = do
        (out, _) <- gpg ["--with-colons", "--list-keys", userId]
        records <- parseRecords (TE.decodeUtf8Lenient (BL.toStrict out))
        maybe
          (throwM (FingerprintNotFound userId))
          pure
          (headMay [field 10 r | r <- records, r.kind == "fpr"])
      testUid = "Test User <test@example.com>"
      colonUid = "Colon: Name (comment\\with backslash) <colon@example.com>"
      revokedUid = "Revoked Uid <revoked@example.com>"
      -- 5番目の副鍵を失効させる`--edit-key`への入力。
      -- `revkey`の直後に確認が来て、その後に理由の番号と、空行で終わる説明が続く。
      revokeFifth =
        [ "key 5"
        , "revkey"
        , "y"
        , "3"
        , "reason: retired"
        , "second line"
        , ""
        , "y"
        , "save"
        ]
  flip finally (runProcess_ (proc "gpgconf" ["--homedir", home, "--kill", "all"])) do
    void (gpg (past <> ["--quick-gen-key", testUid, "ed25519", "cert", "20y"]))
    first <- fingerprintOf "test@example.com"
    let firstArg = convert first
    void (gpg (past <> ["--quick-add-uid", firstArg, colonUid]))
    void (gpg (past <> ["--quick-add-uid", firstArg, revokedUid]))
    void (gpg (past <> ["--quick-add-key", firstArg, "cv25519", "encr", "20y"]))
    void (gpg (past <> ["--quick-add-key", firstArg, "ed25519", "sign", "1y"]))
    void (gpg ["--quick-add-key", firstArg, "ed25519", "auth", "10y"])
    void (gpg ["--quick-add-key", firstArg, "ed25519", "sign,auth", "10y"])
    void (gpg ["--quick-add-key", firstArg, "ed25519", "auth", "10y"])
    void (gpg ["--quick-revoke-uid", firstArg, revokedUid])
    void
      ( gpgWith
          (BL.fromStrict (TE.encodeUtf8 (T.unlines revokeFifth)))
          ["--command-fd", "0", "--edit-key", firstArg]
      )
    void (gpg ["--quick-gen-key", "Second Key <second@example.com>", "rsa3072", "cert", "0"])
    second <- fingerprintOf "second@example.com"
    void (gpg ["--quick-add-key", convert second, "rsa3072", "sign", "0"])
    (exported, _) <- gpg ["--armor", "--export", firstArg, convert second]
    writeBinaryFile file (BL.toStrict exported)
    let certifiedUid = "Certified Key <certified@example.com>"
    void (gpg ["--quick-gen-key", certifiedUid, "ed25519", "cert", "10y"])
    certified <- fingerprintOf "certified@example.com"
    void (gpg ["--local-user", firstArg <> "!", "--quick-sign-key", convert certified])
    let certifiedFile = home </> "certified.asc"
    (certifiedExported, _) <- gpg ["--armor", "--export", convert certified]
    writeBinaryFile certifiedFile (BL.toStrict certifiedExported)
    pure Generated{file, first, second, certifiedFile, certified}
