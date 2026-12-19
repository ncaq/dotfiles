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
  , Verifiers
  , loadVerifiers
  , readKeyring
  , exportPublicArmored
  , importOnto
  , noveltiesOver
  , ownNoveltiesOver
  , gpgEnvironment
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Containers.ListUtils (nubOrd)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Certificate (Certificate (..), Keyring (..), PublicKey (..))
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Listing (Lookup (..), parseCertificates, parseUserIdDetails)
import GpgEarendel.Ssh (parseSshKey)
import GpgEarendel.Status (Novelty, Status (..), importNovelties, parseStatuses)
import Himari
import System.Process.Typed qualified as Process

data GpgError
  = -- | gpgが失敗した。
    GpgFailed [String] ExitCode Text
  | -- | gpgの出力がUTF-8として読めない。
    InvalidOutput [String]
  | -- | 検証のための証明書に、読む対象と同じ主鍵の証明書がある。
    VerifierOverlaps [Text]
  | -- | 公開鍵のファイルのはずのものに、秘密鍵が入っている。
    SecretKeyIncluded FilePath
  | -- | 公開鍵のファイルのはずのものに、取り込める証明書が無い。
    NoPublicKey FilePath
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
    VerifierOverlaps fingerprints ->
      "検証のための証明書に読む対象と同じものがあります: "
        <> unwords (fmap convert fingerprints)
    SecretKeyIncluded path ->
      path <> "に秘密鍵が入っています。公開鍵のファイルと取り違えていないかを確かめてください"
    NoPublicKey path -> path <> "に、取り込める公開鍵の証明書がありません"

-- | 署名を検証するためだけに使う証明書。
--
-- 構築子は公開せず、`loadVerifiers`で作る。
-- 公開鍵のファイルには、主鍵を伴わない単独の失効証明書や署名のように、
-- 取り込むと鍵束にある別の証明書へ合わさるものも入れられる。
-- そのまま読む対象と同じ鍵束へ取り込むと、
-- 読む対象の証明書に検証のためのファイルの失効や署名が付いて書き出されてしまう。
-- 一度別の空の鍵束へ取り込んで書き出し直し、
-- 主鍵に結び付いた証明書だけにしてから使う。
data Verifiers = Verifiers
  { fingerprints :: [Text]
  -- ^ 主鍵のフィンガープリント。
  , exported :: ByteString
  -- ^ 全ての証明書を書き出したもの。
  }

-- | 公開鍵のファイルを、検証のための証明書として読む。
--
-- 全てのファイルを渡された順に空の鍵束へ取り込み、取り込まれた証明書を書き出し直す。
-- それまでに取り込んだ証明書に合わさらない失効証明書があると、
-- gpgは取り込みに失敗するので、そこで止まる。
-- 先に取り込んだ別のファイルの鍵の失効証明書は、その鍵に合わさって止まらない。
-- 黙って捨てられる署名やユーザIDの無い証明書は、書き出し直したものには入らない。
loadVerifiers :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [FilePath] -> m Verifiers
-- 検証のための証明書を使わない時は、gpgを呼ばずに空にする。
loadVerifiers [] = pure Verifiers{fingerprints = [], exported = ""}
loadVerifiers paths = withSystemTempDirectory "gpg-earendel-verifiers" \home -> do
  environment <- gpgEnvironment
  let gpg = runGpgBytes environment home
  for_ paths \path -> void (gpg ["--import", path])
  fingerprints <- listPrimaryFingerprints environment home
  exported <-
    if null fingerprints
      then pure ""
      else gpg (["--export"] <> fmap convert fingerprints)
  pure Verifiers{fingerprints, exported}

-- | 鍵束にある証明書の主鍵のフィンガープリントを、鍵束の順に引く。
listPrimaryFingerprints
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [(String, String)] -> FilePath -> m [Text]
listPrimaryFingerprints environment home = do
  records <- runGpg environment home ["--with-colons", "--list-keys"] >>= parseRecords
  pure [field 10 r | (p, r) <- zip records (drop 1 records), p.kind == "pub", r.kind == "fpr"]

-- | 公開鍵のファイルを読む。
--
-- `verifiers`の証明書は、`path`の署名を検証するためだけに鍵束へ取り込み、書き出さない。
-- `path`と同じ主鍵の証明書が`verifiers`にあると評価を止める。
-- 同じ証明書は取り込んだ時に1つに合わさり、
-- `verifiers`の側にだけある署名や失効までが`path`のものとして書き出されてしまうためである。
readKeyring
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Verifiers -> FilePath -> m Keyring
readKeyring verifiers path = withSystemTempDirectory "gpg-earendel" \home -> do
  environment <- gpgEnvironment
  let gpg = runGpg environment home
  -- 読む対象は、ファイルの中身ではなく、空の鍵束へ実際に取り込まれた証明書にする。
  -- `--import`はユーザIDの無い証明書のように使えないものを捨てるが、
  -- `--import-options show-only`はそれも一覧に出すので、
  -- そちらから取ると鍵束に無い主鍵を一覧しようとして失敗する。
  void (gpg ["--import", path])
  targets <- listPrimaryFingerprints environment home
  -- `verifiers`は主鍵に結び付いた証明書だけなので、主鍵を比べれば重なりを正確に見つけられる。
  let overlaps = filter (`elem` targets) verifiers.fingerprints
  unless (null overlaps) do
    throwM (VerifierOverlaps overlaps)
  unless (null verifiers.fingerprints) do
    -- 鍵束のディレクトリに書いて取り込む。
    -- ディレクトリはこの関数が作ったものなので、名前がぶつからない。
    let verifiersFile = home </> "verifiers.gpg"
    writeBinaryFile verifiersFile verifiers.exported
    void (gpg ["--import", verifiersFile])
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
  -- 読む対象の主鍵と同じ鍵を、同じ作成日時で検証のための証明書が副鍵として持っていると、
  -- フィンガープリントが同じになり、検証のための証明書まで出てくる。
  -- 鍵の持ち主なら作れる組なので、読む対象の主鍵の証明書だけに絞る。
  pure
    Keyring
      { certificates =
          filter (\(c :: Certificate) -> c.primaryKey.fingerprint `elem` targets) certificates
      }

-- | 公開鍵のファイルを、gpgがASCII armorの公開鍵として書き出し直したもの。
--
-- 外の送り先へ渡す公開鍵は、ファイルの中身そのものではなく、これにする。
-- ファイルの中身を自分で確かめるより、gpgが公開鍵として書き出したものだけを渡す方が確実である。
-- 空の鍵束へ取り込んでから書き出すので、公開鍵のブロックの前後に付いた文は落ち、
-- ASCII armorではないファイルもASCII armorになる。
-- gpgが書き出したファイルなら、書き出し直しても元と同じものになる。
--
-- 秘密鍵が入っているファイルは断る。
-- 書き出し直せば公開鍵の部分だけになるが、
-- 公開鍵のファイルと秘密鍵を書き出したファイルを取り違えているので、黙って進めずに気付かせる。
-- 秘密鍵は、一覧に`sec`と`ssb`の行として出る。
exportPublicArmored
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> m Text
exportPublicArmored path = withSystemTempDirectory "gpg-earendel-export" \home -> do
  environment <- gpgEnvironment
  let gpg = runGpg environment home
  records <- gpg ["--show-keys", "--with-colons", path] >>= parseRecords
  when (any (\(r :: Record) -> r.kind `elem` ["sec", "ssb"]) records) do
    throwM (SecretKeyIncluded path)
  void (gpg ["--import", path])
  -- ユーザIDの無い証明書のように、取り込まれずに捨てられるものしか無いと、何も書き出されない。
  exported <- gpg ["--armor", "--export"]
  when (T.null exported) (throwM (NoPublicKey path))
  pure exported

-- | `base`の証明書だけを取り込んだ鍵束へ`path`のファイルを取り込み、gpgの状態の行を返す。
--
-- `path`に`base`には無いものがあるかを、gpg自身に判断させるのに使う。
-- 取り込みで何かが足されれば、状態の行の`IMPORT_OK`がそれを知らせる。
-- 副鍵の有無だけでなく、ユーザIDや失効や他の鍵による証明まで、同じ仕組みで拾える。
importOnto
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => ByteString -> FilePath -> m Text
importOnto = importOntoWith []

-- | `importOnto`の、`path`を取り込む時のgpgの引数を足せるもの。
importOntoWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => [String] -> ByteString -> FilePath -> m Text
importOntoWith options base path = withSystemTempDirectory "gpg-earendel-import" \home -> do
  environment <- gpgEnvironment
  let baseFile = home </> "base.gpg"
  writeBinaryFile baseFile base
  void (runGpg environment home ["--import", baseFile])
  runGpg environment home (["--status-fd", "1"] <> options <> ["--import", path])

-- | `path`のファイルにあって、`base`の証明書には無いものの種類。
--
-- 空なら、`base`は`path`にあるものを全て持っている。
-- `base`の側にだけあるものは数えない。
noveltiesOver
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => ByteString -> FilePath -> m [Novelty]
noveltiesOver base path = importOnto base path >>= novelties

-- | `noveltiesOver`の、他の鍵による証明を数えないもの。
--
-- 他の鍵による証明を除いて配る相手と比べるのに使う。
-- `import-minimal`は、取り込む時にユーザIDごとの最新の自己署名だけを残して、他の署名を落とす。
-- 副鍵と、副鍵の失効と、期限の更新は落とさないので、今まで通り数える。
ownNoveltiesOver
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => ByteString -> FilePath -> m [Novelty]
ownNoveltiesOver base path =
  importOntoWith ["--import-options", "import-minimal"] base path >>= novelties

-- | 取り込みの状態の行から、新しかったものの種類を取り出す。
novelties :: (MonadThrow m) => Text -> m [Novelty]
novelties output = do
  statuses <- parseStatuses output
  pure (nubOrd (concat [importNovelties reason | Imported reason <- statuses]))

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

-- | 一時的な鍵束でgpgを呼んで、標準出力を文字列として返す。
runGpg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => [(String, String)]
  -> FilePath
  -> [String]
  -> m Text
runGpg environment home args = do
  out <- runGpgBytes environment home args
  either (const (throwM (InvalidOutput args))) pure (TE.decodeUtf8' out)

-- | 一時的な鍵束でgpgを呼んで、標準出力をそのまま返す。
--
-- `--no-autostart`を付けて、gpg-agentを起動させない。
-- 公開鍵だけを扱うのでagentは要らず、起動させると一時的なディレクトリを消した後に残ってしまう。
runGpgBytes
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => [(String, String)]
  -> FilePath
  -> [String]
  -> m ByteString
runGpgBytes environment home args = do
  let fullArgs = ["--batch", "--no-autostart", "--homedir", home] <> args
  logDebugN ("gpg " <> convert (unwords fullArgs))
  (code, out, err) <- readProcess (Process.setEnv environment (proc "gpg" fullArgs))
  case code of
    ExitSuccess -> pure (BL.toStrict out)
    -- エラーの文は人が読むためのものなので、UTF-8として読めないバイトがあっても置き換えて読む。
    -- 厳密に読むと、本来の失敗の原因が出力を読めないことに置き換わってしまう。
    ExitFailure _ -> throwM (GpgFailed args code (TE.decodeUtf8Lenient (BL.toStrict err)))
