-- | flakeのinputのソースを、niks3へ登録する。
--
-- Nixはflake.lockで固定したinputを取得する時に、
-- 取得元へ行く前にsubstituterから取れないかを試す。
-- Nixの`src/libfetchers/fetchers.cc`の`Input::fetch`が、
-- narHashを持つfinalなinputのstoreパスを計算して`ensurePath`で取りに行き、
-- `src/libflake/lockfile.cc`がflake.lockのinputを暗黙にfinalとして扱う。
-- なのでinputのソースを載せておけば、
-- CIのランナやホストはGitHubのような取得元へ行かずにキャッシュから取れて、
-- GitHub APIのレート制限や取得元の障害の影響も受けなくなる。
--
-- ソースは評価の途中で取得するだけでビルドの出力ではないので、
-- `nix-fast-build`の登録にも`post-build-hook`にも載らない。
-- そのためここで別に登録する。
--
-- 載せるのはinputだけで、このflake自身のソースは載せない。
-- 自身のソースはコミットごとに変わって溜まっていくのに、
-- `github:ncaq/dotfiles`のように参照する側はnarHashを知らないので、
-- substituterから取ることが無いためである。
module DotfilesCheck.FlakeInput
  ( inputPaths
  , pushFlakeInputs
  ) where

import Data.Containers.ListUtils (nubOrd)
import Data.Text qualified as T
import DotfilesCheck.Failure (FlakeInputFailure (..))
import DotfilesCheck.Niks3 (missingPaths, pushPaths)
import Himari

-- | `nix flake archive --json`の出力の1つのflakeのうち、使う部分。
data ArchivedFlake = ArchivedFlake
  { path :: Maybe Text
  -- ^ ソースのstoreパス。
  -- 同じリポジトリを指す相対パスのinputは自分のstoreパスを持たないので、
  -- Nixの`src/nix/flake.cc`の`CmdFlakeArchive`は`path`を出さずに`inputs`だけを出す。
  , inputs :: Map Text ArchivedFlake
  -- ^ inputの名前と、そのinput。inputのinputも同じ形で入れ子になる。
  }
  deriving stock (Eq, Show)

instance FromJSON ArchivedFlake where
  parseJSON = withObject "ArchivedFlake" \o ->
    ArchivedFlake <$> o .:? "path" <*> (fromMaybe mempty <$> o .:? "inputs")

-- | `nix flake archive --json`の出力から、入れ子のものも含めたinputのソースのstoreパスを取り出す。
--
-- このflake自身のソースは含めない。
-- `path`の無いinputは飛ばして、そのinputのinputは辿る。
inputPaths :: Value -> Either String [Text]
inputPaths value = case fromJSON value of
  Success flake -> Right (nubOrd (descendants flake))
  Error err -> Left err
 where
  descendants :: ArchivedFlake -> [Text]
  descendants flake =
    concat [toList input.path <> descendants input | input <- toList flake.inputs]

-- | 作業ディレクトリのflakeのinputのソースのうち、niks3のサーバにまだ無いものを登録する。
--
-- `nix flake archive`は`--to`を付けないと、inputを手元のストアへ取得するだけになる。
-- 評価で既に取得していれば何もしない。
pushFlakeInputs :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Text -> m ()
pushFlakeInputs server = do
  (code, out) <- readProcessStdout (proc "nix" ["flake", "archive", "--json"])
  unless (code == ExitSuccess) (throwM code)
  paths <- either (throwM . ArchiveOutputUnreadable) pure (eitherDecode out >>= inputPaths)
  missing <- missingPaths server paths
  if null missing
    then logInfoN ("flakeの" <> T.show (length paths) <> "個のinputは、全て登録済みです")
    else do
      logInfoN
        ( "flakeの"
            <> T.show (length paths)
            <> "個のinputのうち、未登録の"
            <> T.show (length missing)
            <> "個を登録します"
        )
      pushPaths missing
