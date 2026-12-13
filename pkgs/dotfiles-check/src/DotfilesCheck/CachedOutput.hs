-- | `nix-fast-build`がキャッシュ済みとして飛ばした属性の出力を、niks3へ登録する。
--
-- `--skip-cached`は、出力がどこかのsubstituterにある属性をビルドも登録もせずに飛ばす。
-- 飛ばす判定はホストのnix-daemonのsubstituterの全てで行うので、
-- niks3-privateにだけある属性も飛ばされて、niks3-publicには載らないままになる。
-- 例えばbulletで先にビルドした構成は、bulletの`post-build-hook`がniks3-privateへ登録するので、
-- その後にCIを通っても登録されない。
--
-- 手元のストアにある属性は、`nix-fast-build`が出力を登録するので、ここでは扱わない。
-- 扱うのは、手元のストアに無くsubstituterにある属性である。
-- そのうち登録先にnarinfoが無い出力だけを取得して、クロージャごと登録する。
-- 登録先にある出力まで取得すると、
-- 手元で`--push-public`を付けた時に、seminarのモデルを含む100GiBを超えるクロージャまで取得してしまう。
module DotfilesCheck.CachedOutput
  ( cachedOutputs
  , narinfoUrl
  , pushCachedOutputs
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Containers.ListUtils (nubOrd)
import Data.Text qualified as T
import DotfilesCheck.Failure (CachedOutputFailure (..))
import Himari
import Network.HTTP.Simple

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

-- | バイナリキャッシュのURLと、storeパスから、そのパスのnarinfoのURLを作る。
--
-- storeパスとして読めない時は`Nothing`にする。
narinfoUrl :: Text -> Text -> Maybe Text
narinfoUrl cache path = do
  name <- T.stripPrefix "/nix/store/" path
  let digest = T.takeWhile (/= '-') name
  guard (T.length digest == 32 && T.length name > 33)
  pure (T.dropWhileEnd (== '/') cache <> "/" <> digest <> ".narinfo")

-- | 結果ファイルを読んで、キャッシュ済みとして飛ばした属性の出力のうち、
-- niks3のサーバにまだ無いものを取得して登録する。
--
-- niks3のサーバはバイナリキャッシュも同じURLで配っているので、narinfoもそこへ問い合わせる。
-- 登録には`niks3 push`を使い、宛先と認証は`nix-fast-build`と同じ環境変数から読ませる。
pushCachedOutputs :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Text -> FilePath -> m ()
pushCachedOutputs server resultFile = do
  content <- liftIO (BL.readFile resultFile)
  paths <- either (throwM . ResultFileUnreadable resultFile) pure (cachedOutputs content)
  absences <- pooledMapConcurrentlyN 16 isMissing paths
  let missing = [path | (path, absent) <- zip paths absences, absent]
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
      run "nix-store" ("--realise" : missing)
      run "niks3" ("push" : missing)
 where
  isMissing path = do
    url <- maybe (throwM (StorePathUnreadable path)) pure (narinfoUrl server path)
    request <- setRequestMethod "HEAD" <$> parseRequest (convert url)
    status <- getResponseStatusCode <$> httpNoBody request
    case status of
      200 -> pure False
      404 -> pure True
      _ -> throwM (NarinfoUnexpectedStatus url status)
  run command arguments = do
    code <- runProcess (setStdout nullStream (proc command (convert <$> arguments)))
    unless (code == ExitSuccess) (throwM code)
