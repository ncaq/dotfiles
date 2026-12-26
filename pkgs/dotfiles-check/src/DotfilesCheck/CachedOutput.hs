-- | `nix-fast-build`がキャッシュ済みとして飛ばした属性の出力を、niks3へ登録する。
--
-- `--skip-cached`は、出力がどこかのsubstituterにある属性をビルドも登録もせずに飛ばす。
-- 飛ばす判定はホストのnix-daemonのsubstituterの全てで行うので、
-- niks3-privateにだけある属性も飛ばされて、niks3-publicには載らないままになる。
-- 例えばbulletで先にビルドした構成は、bulletの`post-build-hook`がniks3-privateへ登録するので、
-- その後にCIを通っても登録されない。
module DotfilesCheck.CachedOutput
  ( cachedOutputs
  , pushCachedOutputs
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Containers.ListUtils (nubOrd)
import Data.Text qualified as T
import DotfilesCheck.Failure (CachedOutputFailure (..))
import DotfilesCheck.Niks3 (missingPaths, pushPaths)
import Himari

-- | `nix-fast-build`の結果ファイルの1つの結果のうち、使う部分。
data BuildResult = BuildResult
  { resultType :: Text
  -- ^ 評価の結果は`EVAL`。ビルドや登録の結果も同じファイルに並ぶ。
  , cacheStatus :: Maybe Text
  -- ^ 評価の時の出力の在りか。
  -- `cached`はsubstituterにだけあり、`local`は手元のストアにあり、`notBuilt`はどこにも無い。
  , outputs :: Map Text Text
  -- ^ 出力の名前とstoreパス。
  }
  deriving stock (Eq, Show)

instance FromJSON BuildResult where
  parseJSON = withObject "BuildResult" \o ->
    BuildResult <$> o .: "type" <*> o .:? "cacheStatus" <*> (fromMaybe mempty <$> o .:? "outputs")

newtype ResultFile = ResultFile [BuildResult]
  deriving stock (Eq, Show)

instance FromJSON ResultFile where
  parseJSON = withObject "ResultFile" \o -> ResultFile <$> o .: "results"

-- | `nix-fast-build`の`--result-file`のJSONから、キャッシュ済みとして飛ばした属性の出力を取り出す。
--
-- 手元のストアにある属性は、`nix-fast-build`が出力を登録するので含めない。
-- 取り出すのは、手元のストアに無くsubstituterにある属性の出力である。
cachedOutputs :: LazyByteString -> Either String [Text]
cachedOutputs = fmap select . eitherDecode
 where
  select (ResultFile results) =
    nubOrd
      [ path
      | result <- results
      , result.resultType == "EVAL"
      , result.cacheStatus == Just "cached"
      , path <- toList result.outputs
      ]

-- | 結果ファイルを読んで、キャッシュ済みとして飛ばした属性の出力のうち、
-- niks3のサーバにまだ無いものを取得して、クロージャごと登録する。
pushCachedOutputs :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Text -> FilePath -> m ()
pushCachedOutputs server resultFile = do
  content <- liftIO (BL.readFile resultFile)
  paths <- either (throwM . ResultFileUnreadable resultFile) pure (cachedOutputs content)
  -- 登録先にある出力まで取得すると、
  -- 手元で`--push-public`を付けた時に、seminarのモデルを含む100GiBを超えるクロージャまで取得してしまう。
  missing <- missingPaths server paths
  if null missing
    then
      logInfoN
        ("キャッシュ済みとして飛ばした" <> T.show (length paths) <> "個の出力は、全て登録済みです")
    else do
      logInfoN
        ( "キャッシュ済みとして飛ばした"
            <> T.show (length paths)
            <> "個の出力のうち、未登録の"
            <> T.show (length missing)
            <> "個を取得して登録します"
        )
      -- ルートを指定しないと`nix-store`が警告を出すので、GCのルートを指定する。
      -- 登録が終わるまでGCから守る効果もあるが、ホストで直接動かした時だけである。
      -- コンテナの中のセルフホステッドランナでは、ホストのGCがこのルートを辿れない。
      -- ルートは登録が終われば要らないので、一時ディレクトリに作って一緒に片付ける。
      -- 複数のパスを渡すと、`root`と`root-2`のように連番のルートが作られる。
      withSystemTempDirectory "dotfiles-check-gc-root" \directory -> do
        code <-
          runProcess
            ( setStdout
                nullStream
                ( proc
                    "nix-store"
                    ("--realise" : "--add-root" : (directory </> "root") : (convert <$> missing))
                )
            )
        unless (code == ExitSuccess) (throwM code)
        pushPaths missing
