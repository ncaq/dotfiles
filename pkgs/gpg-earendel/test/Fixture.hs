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

import Data.Bits (shiftL, shiftR, testBit, (.&.), (.|.))
import Data.ByteString qualified as B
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
  -- ^ RSA 4096の証明書。
  , certifiedFile :: FilePath
  -- ^ `certified`だけを書き出したファイル。
  , certified :: Text
  -- ^ `first`の主鍵がユーザIDを証明した、別の証明書。
  , uidlessFile :: FilePath
  -- ^ ユーザIDを全て落とした`second`の証明書だけを書き出したファイル。
  , disguisedFile :: FilePath
  -- ^ `certified`の後ろに、`first`の副鍵を主鍵に見せかけたパケットを足したファイル。
  , revokingFile :: FilePath
  -- ^ `file`の後ろに、`certified`の失効証明書を足したファイル。
  , shadowedFile :: FilePath
  -- ^ `shadowed`だけを書き出したファイル。
  , shadowed :: Text
  -- ^ 主鍵と同じ鍵が、別の証明書の副鍵にもなっている証明書。
  , shadowingFile :: FilePath
  -- ^ `shadowed`の主鍵と同じ鍵を副鍵に持つ証明書だけを書き出したファイル。
  }
  deriving stock (Eq, Show)

-- | テスト鍵を作る途中の失敗。
data FixtureError
  = -- | 作ったはずの鍵のフィンガープリントが一覧に無い。
    FingerprintNotFound String
  | -- | 書き出しのバイト列に副鍵のパケットが無い。
    SubkeyPacketNotFound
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
-- 2つ目の証明書は、有効期限の無いRSA 4096の主鍵と、署名、暗号、認証の副鍵を持つ。
-- 楕円曲線ではなくRSAの鍵を使う場合に、鍵の素材やSSHの公開鍵も読めるかを確かめるためである。
--
-- 3つ目の証明書は、1つ目の主鍵がユーザIDを証明したもので、別のファイルに1つだけ書き出す。
-- 別の主鍵で証明した鍵を、その主鍵の公開鍵と分けて置く場合を再現する。
--
-- 他に、取り込みの時に食い違いが起きる中身のファイルを書き出す。
--
-- - `uidlessFile`: ユーザIDを全て落とした2つ目の証明書。
--   `--import`は捨てるが`--import-options show-only`は一覧に出す証明書を再現する
-- - `disguisedFile`: 3つ目の証明書の後ろに、1つ目の副鍵のパケットを主鍵のタグに書き換えて足したもの。
--   ユーザIDの無い主鍵のパケットなので`--import`は捨てるが、
--   `show-only`では検証のための証明書の副鍵と同じフィンガープリントの主鍵に見える場合を再現する
-- - `revokingFile`: 1つ目と2つ目の証明書の後ろに、3つ目の失効証明書を足したもの。
--   検証のためのファイルにある単独の失効証明書が、読む対象に合わさる場合を再現する
-- - `shadowedFile`と`shadowingFile`: 読む対象の主鍵と、検証のための証明書の副鍵が同じ鍵になっている組。
--   `--check-sigs`が副鍵のフィンガープリントにも一致して、検証のための証明書まで一覧に出す場合を再現する。
--   フィンガープリントは鍵の素材と作成日時から決まるので、
--   読む対象の主鍵を作った日時に時刻をそろえ、その鍵を既存の鍵として副鍵に足す。
--   副鍵は主鍵より古くできないので、検証のための証明書の主鍵はそれより前に作る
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
    -- 開発環境ではgpg-vaultの`no-autostart`がこの鍵束にも効いて、gpgがagentを自分では起動しない。
    runProcess_ (proc "gpgconf" ["--homedir", home, "--launch", "gpg-agent"])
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
    void (gpg ["--quick-gen-key", "Second Key <second@example.com>", "rsa4096", "cert", "0"])
    second <- fingerprintOf "second@example.com"
    void (gpg ["--quick-add-key", convert second, "rsa4096", "sign", "0"])
    void (gpg ["--quick-add-key", convert second, "rsa4096", "encr", "0"])
    void (gpg ["--quick-add-key", convert second, "rsa4096", "auth", "0"])
    (exported, _) <- gpg ["--armor", "--export", firstArg, convert second]
    writeBinaryFile file (BL.toStrict exported)
    let certifiedUid = "Certified Key <certified@example.com>"
    void (gpg ["--quick-gen-key", certifiedUid, "ed25519", "cert", "10y"])
    certified <- fingerprintOf "certified@example.com"
    void (gpg ["--local-user", firstArg <> "!", "--quick-sign-key", convert certified])
    let certifiedFile = home </> "certified.asc"
    (certifiedExported, _) <- gpg ["--armor", "--export", convert certified]
    writeBinaryFile certifiedFile (BL.toStrict certifiedExported)
    -- ユーザIDを全て落とした`second`の証明書。
    -- `--import`はユーザIDの無い証明書を捨てるが、`--import-options show-only`は一覧に出す。
    let uidlessFile = home </> "uidless.gpg"
    (uidless, _) <- gpg ["--export", "--export-filter", "keep-uid=uid = nobody", convert second]
    writeBinaryFile uidlessFile (BL.toStrict uidless)
    -- `certified`の後ろに、`first`の副鍵のパケットを主鍵のタグに書き換えて足したもの。
    let disguisedFile = home </> "disguised.gpg"
    (certifiedBinary, _) <- gpg ["--export", convert certified]
    (firstBinary, _) <- gpg ["--export", firstArg]
    disguised <-
      maybe
        (throwM SubkeyPacketNotFound)
        pure
        (disguiseSubkeyAsPrimary (BL.toStrict firstBinary))
    writeBinaryFile disguisedFile (BL.toStrict certifiedBinary <> disguised)
    -- gpgは鍵を作る時に失効証明書を`openpgp-revocs.d`に置く。
    -- 誤って取り込まないように鎧の開始の行の頭に`:`が付いているので外す。
    let revokingFile = home </> "revoking.asc"
    revocation <-
      TE.decodeUtf8Lenient
        <$> liftIO (B.readFile (home </> "openpgp-revocs.d" </> convert certified <> ".rev"))
    let armorBegin = "-----BEGIN PGP PUBLIC KEY BLOCK-----"
    writeBinaryFile
      revokingFile
      (BL.toStrict exported <> TE.encodeUtf8 (T.replace (":" <> armorBegin) armorBegin revocation))
    let shadowedUid = "Shadowed Key <shadowed@example.com>"
        shadowingUid = "Shadowing Key <shadowing@example.com>"
        shadowedTime = ["--faked-system-time", "20210101T000000!"]
    void
      ( gpg
          ( ["--faked-system-time", "20190101T000000!"]
              <> ["--quick-gen-key", shadowingUid, "ed25519", "cert", "0"]
          )
      )
    void (gpg (shadowedTime <> ["--quick-gen-key", shadowedUid, "ed25519", "cert", "0"]))
    shadowed <- fingerprintOf "shadowed@example.com"
    shadowing <- fingerprintOf "shadowing@example.com"
    (shadowedListing, _) <- gpg ["--with-colons", "--with-keygrip", "--list-keys", convert shadowed]
    shadowedRecords <- parseRecords (TE.decodeUtf8Lenient (BL.toStrict shadowedListing))
    shadowedKeygrip <-
      maybe
        (throwM (FingerprintNotFound "shadowed@example.com"))
        pure
        (headMay [field 10 r | r <- shadowedRecords, r.kind == "grp"])
    -- `addkey`の13番で、keygripを指して既存の鍵を副鍵に足す。
    -- 能力の切り替えは何もせずに抜け、有効期限は無しにする。
    void
      ( gpgWith
          ( BL.fromStrict
              (TE.encodeUtf8 (T.unlines ["addkey", "13", shadowedKeygrip, "Q", "0", "save"]))
          )
          (shadowedTime <> ["--expert", "--command-fd", "0", "--edit-key", convert shadowing])
      )
    -- フィンガープリントで書き出すと副鍵にも一致して両方の証明書が出るので、ユーザIDで書き出す。
    let shadowedFile = home </> "shadowed.gpg"
        shadowingFile = home </> "shadowing.gpg"
    (shadowedExported, _) <- gpg ["--export", "shadowed@example.com"]
    writeBinaryFile shadowedFile (BL.toStrict shadowedExported)
    (shadowingExported, _) <- gpg ["--export", "shadowing@example.com"]
    writeBinaryFile shadowingFile (BL.toStrict shadowingExported)
    pure
      Generated
        { file
        , first
        , second
        , certifiedFile
        , certified
        , uidlessFile
        , disguisedFile
        , revokingFile
        , shadowedFile
        , shadowed
        , shadowingFile
        }

-- | 公開鍵の書き出しのバイト列から、最初の副鍵のパケットを取り出し、主鍵のパケットのタグに書き換える。
--
-- ユーザIDも自己署名も無い主鍵のパケットになるので、`--import`は捨てる。
-- フィンガープリントは鍵の素材から決まるので、元の副鍵と同じになる。
-- パケットのヘッダは古い形式と新しい形式の両方を読み、長さの書き方は元のまま残す。
disguiseSubkeyAsPrimary :: ByteString -> Maybe ByteString
disguiseSubkeyAsPrimary bytes = do
  (tag, header, body, rest) <- splitPacket bytes
  if tag == subkeyTag
    then (<> body) <$> retag header
    else disguiseSubkeyAsPrimary rest
 where
  subkeyTag = 14
  primaryTag = 6
  retag header = do
    (ctb, remaining) <- B.uncons header
    pure
      if testBit ctb 6
        then B.cons (0xc0 .|. primaryTag) remaining
        else B.cons (0x80 .|. shiftL primaryTag 2 .|. (ctb .&. 3)) remaining

-- | 先頭のパケットを、タグとヘッダと中身と残りに分ける。
splitPacket :: ByteString -> Maybe (Word8, ByteString, ByteString, ByteString)
splitPacket bytes = do
  (ctb, afterCtb) <- B.uncons bytes
  if
    | not (testBit ctb 7) -> Nothing
    | testBit ctb 6 -> do
        (o1, afterO1) <- B.uncons afterCtb
        (lengthSize, len) <-
          if
            | o1 < 192 -> Just (1, fromIntegral o1)
            | o1 < 224 -> do
                (o2, _) <- B.uncons afterO1
                Just (2, (fromIntegral o1 - 192) * 256 + fromIntegral o2 + 192)
            | o1 == 255 -> Just (5, bigEndian (B.take 4 afterO1))
            | otherwise -> Nothing
        split (ctb .&. 0x3f) (1 + lengthSize) len
    | otherwise -> do
        lengthSize <- case ctb .&. 3 of
          0 -> Just 1
          1 -> Just 2
          2 -> Just 4
          _ -> Nothing
        split (shiftR ctb 2 .&. 0x0f) (1 + lengthSize) (bigEndian (B.take lengthSize afterCtb))
 where
  split tag headerSize len =
    let (header, afterHeader) = B.splitAt headerSize bytes
        (body, rest) = B.splitAt len afterHeader
     in Just (tag, header, body, rest)
  bigEndian :: ByteString -> Int
  bigEndian = B.foldl' (\acc w -> acc * 256 + fromIntegral w) 0
