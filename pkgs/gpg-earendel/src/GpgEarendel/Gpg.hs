-- | gpgの呼び出し。
--
-- 公開鍵のファイルを、空の一時的な鍵束へ取り込んでから読む。
-- 普段の鍵束を触らないためである。
-- `--show-keys`なら取り込まずに読めるが、署名の検証と`--edit-key`と`--export-ssh-key`は、
-- 鍵束にある鍵にしか使えない。
--
-- 別の主鍵が証明した署名は、その主鍵が鍵束に無いと検証できずに`missingKey`になる。
-- 検証のためだけに別の公開鍵のファイルも取り込めるようにして、
-- 書き出すのは読む対象のファイルにある証明書だけにする。
module GpgEarendel.Gpg
  ( GpgError (..)
  , readKeyring
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Text.Encoding qualified as TE
import GpgEarendel.Certificate (Certificate (..), Keyring (..), PublicKey (..))
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Listing (Lookup (..), parseCertificates, parseUserIdDetails)
import GpgEarendel.Ssh (parseSshKey)
import Himari
import System.Process.Typed qualified as Process

data GpgError
  = -- | gpgが失敗した。
    GpgFailed [String] ExitCode Text
  | -- | gpgの出力がUTF-8として読めない。
    InvalidOutput [String]
  | -- | 検証のためのファイルに、読む対象と同じ証明書がある。
    VerifierOverlaps FilePath [Text]
  deriving stock (Eq, Show)

instance Exception GpgError where
  displayException = \case
    GpgFailed args code message ->
      "gpgが失敗しました("
        <> show code
        <> "): gpg "
        <> unwords args
        <> "\n"
        <> convert message
    InvalidOutput args -> "gpgの出力がUTF-8として読めません: gpg " <> unwords args
    VerifierOverlaps path fingerprints ->
      path
        <> "には読む対象と同じ証明書があります: "
        <> unwords (fmap convert fingerprints)

-- | 公開鍵のファイルを読む。
--
-- `verifiers`の公開鍵のファイルは、`path`の署名を検証するためだけに鍵束へ取り込み、書き出さない。
-- `path`と同じ証明書が`verifiers`にあると評価を止める。
-- 同じ証明書は取り込んだ時に1つに合わさり、
-- `verifiers`の側にだけある署名や失効までが`path`のものとして書き出されてしまうためである。
readKeyring
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [FilePath] -> FilePath -> m Keyring
readKeyring verifiers path = withSystemTempDirectory "gpg-earendel" \home -> do
  environment <- gpgEnvironment
  let gpg = runGpg environment home
      primaryFingerprints records =
        [field 10 r | (p, r) <- zip records (drop 1 records), p.kind == "pub", r.kind == "fpr"]
  -- 読む対象は、ファイルの中身ではなく、空の鍵束へ実際に取り込まれた証明書にする。
  -- `--import`はユーザIDの無い証明書のように使えないものを捨てるが、
  -- `--import-options show-only`はそれも一覧に出すので、
  -- そちらから取ると鍵束に無い主鍵を一覧しようとして失敗する。
  void (gpg ["--import", path])
  targets <- primaryFingerprints <$> (gpg ["--with-colons", "--list-keys"] >>= parseRecords)
  for_ verifiers \verifier -> do
    -- 検証のためのファイルは取り込む前に、ファイルにある全ての主鍵と比べる。
    -- 取り込まれないものまで比べて止まるのは、安全な側に倒れるだけである。
    overlaps <-
      filter (`elem` targets) . primaryFingerprints
        <$> ( gpg ["--with-colons", "--import-options", "show-only", "--import", verifier]
                >>= parseRecords
            )
    unless (null overlaps) do
      throwM (VerifierOverlaps verifier overlaps)
    void (gpg ["--import", verifier])
  -- 一覧は引数の順ではなく鍵束の順に並ぶ。
  -- `path`を先に取り込んでいるので、検証のための鍵が無い時と同じ順になる。
  -- 証明書が無い時に引数を空にすると全ての鍵が並ぶので、一覧を引かない。
  let listingArgs =
        ["--with-colons", "--fixed-list-mode", "--with-keygrip", "--with-key-data", "--check-sigs"]
  listing <-
    if null targets
      then pure []
      else gpg (listingArgs <> fmap convert targets) >>= parseRecords
  certificates <-
    parseCertificates
      Lookup
        { userIdDetails = \fingerprint ->
            gpg ["--with-colons", "--edit-key", convert fingerprint, "quit"] >>= parseUserIdDetails
        , -- 末尾の`!`が無いと、gpgが同じ主鍵の別の副鍵を選ぶことがある。
          -- 付けると失効や期限切れの鍵でもそのまま書き出すが、
          -- 失効した鍵では`parseCertificates`がそもそも引かない。
          sshKey = \fingerprint ->
            gpg ["--export-ssh-key", convert fingerprint <> "!"] >>= parseSshKey
        }
      listing
  -- `--check-sigs`は渡したフィンガープリントを副鍵にも一致させ、その副鍵を持つ証明書を丸ごと出す。
  -- 検証のための証明書の副鍵と同じフィンガープリントの主鍵が読む対象にあると、
  -- 検証のための証明書まで出てくるので、読む対象の主鍵の証明書だけに絞る。
  pure
    Keyring
      { certificates =
          filter (\(c :: Certificate) -> c.primaryKey.fingerprint `elem` targets) certificates
      }

-- | gpgを呼ぶ環境変数。
--
-- 出力の決まり文句が訳されると読めなくなるので、ロケールをC.UTF-8にする。
-- gettextは`LANGUAGE`を`LC_ALL`より優先することがあるので消す。
-- ユーザIDのUTF-8はそのまま出したいので、`C`ではなく`C.UTF-8`にする。
gpgEnvironment :: (MonadIO m) => m [(String, String)]
gpgEnvironment = do
  environment <- getEnvironment
  pure
    ( ("LC_ALL", "C.UTF-8")
        : filter (\(name, _) -> name `notElem` ["LC_ALL", "LANGUAGE"]) environment
    )

-- | 一時的な鍵束でgpgを呼んで、標準出力を返す。
--
-- `--no-autostart`を付けて、gpg-agentを起動させない。
-- 公開鍵だけを扱うのでagentは要らず、起動させると一時的なディレクトリを消した後に残ってしまう。
runGpg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => [(String, String)]
  -> FilePath
  -> [String]
  -> m Text
runGpg environment home args = do
  let fullArgs = ["--batch", "--no-autostart", "--homedir", home] <> args
  logDebugN ("gpg " <> convert (unwords fullArgs))
  (code, out, err) <- readProcess (Process.setEnv environment (proc "gpg" fullArgs))
  case code of
    ExitSuccess -> decode out
    -- エラーの文は人が読むためのものなので、UTF-8として読めないバイトがあっても置き換えて読む。
    -- 厳密に読むと、本来の失敗の原因が出力を読めないことに置き換わってしまう。
    ExitFailure _ -> throwM (GpgFailed args code (TE.decodeUtf8Lenient (BL.toStrict err)))
 where
  decode bytes =
    either (const (throwM (InvalidOutput args))) pure (TE.decodeUtf8' (BL.toStrict bytes))
