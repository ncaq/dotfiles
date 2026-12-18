-- | コマンドライン引数の解釈と、失敗の終了コードへの変換。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
module DotfilesCheck.Cli
  ( Options (..)
  , optionsArguments
  , parserInfo
  , run
  ) where

import Data.Text qualified as T
import DotfilesCheck.Arguments (Invocation (..), evaluatesOnly, fastBuildArguments, niks3Server)
import DotfilesCheck.CachedOutput (pushCachedOutputs)
import DotfilesCheck.Failure (CachedOutputFailure, MemoryFailure, Niks3Failure)
import DotfilesCheck.FlakeInput (pushFlakeInputs)
import DotfilesCheck.Memory (readMemoryLimit)
import DotfilesCheck.Output (Output (..), outputFlag, outputName, selectOutputs)
import DotfilesCheck.Plan (planEvaluation)
import DotfilesCheck.System (currentSystem)
import GHC.Conc (getNumProcessors)
import Himari
import Options.Applicative

-- | コマンドライン引数。
data Options = Options
  { outputs :: [Output]
  -- ^ 処理する出力。重複は無く、1つ以上ある。
  , pushPublic :: Bool
  -- ^ ビルドしたものを、手元のシークレットで公開のniks3サーバへ登録するか。
  , extraArguments :: [Text]
  -- ^ `--`より後ろの、`nix-fast-build`へそのまま渡す引数。
  }
  deriving stock (Eq, Show)

-- | 引数を解釈して、チェックを実行する。
--
-- 引数が誤っている時は、使い方を標準エラー出力へ出して`ExitFailure 1`にする。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [String] -> m ()
run args = do
  options <- liftIO . handleParseResult $ execParserPure defaultPrefs parserInfo args
  if options.pushPublic then checkWithPublicToken options else check options

-- | 公開のniks3サーバの認証トークンを用意して、同じチェックを登録付きで実行し直す。
--
-- CIでは`ncaq/nix-composite-action`が、登録の宛先とトークンのファイルを環境変数で渡してくる。
-- 手元では`niks3-run-ncaq-public`が、sopsで復号したトークンで同じ環境変数を用意する。
-- その下でこのプログラムを起動し直すので、登録の経路は`check`の中でCIと同じものになる。
-- 出力をいくつ処理しても、復号は1回で済む。
--
-- 失敗した時は、説明は起動したプログラムが既に出しているので、その終了コードをそのまま伝える。
checkWithPublicToken :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Options -> m ()
checkWithPublicToken options = do
  self <- getExecutablePath
  logInfoN "niks3-publicの認証トークンを復号して、ビルドしたものを登録しながらチェックを実行します"
  code <-
    runProcess
      ( proc
          "niks3-run-ncaq-public"
          (self : (convert <$> optionsArguments options{pushPublic = False}))
      )
  unless (code == ExitSuccess) (throwM code)

-- | 今のマシンを調べて、作業ディレクトリのflakeの出力を`nix-fast-build`で評価してビルドする。
--
-- `nix-fast-build`は1回に1つの出力しか受け取らないので、出力ごとに順に起動する。
-- 失敗した時は、説明は`nix-fast-build`自身が既に出しているので、
-- 残りの出力を処理せずに、その終了コードをそのまま伝える。
--
-- 登録先がある時は、flakeのinputのソースを`pushFlakeInputs`で登録する。
-- その失敗だけは、全ての出力を処理した後で`ExitFailure 1`にする。
-- `nix-fast-build`がキャッシュ済みとして飛ばした属性も、
-- 終わった後に`pushCachedOutputs`で登録する。
-- `--dry-run`で評価だけを行う時は、キャッシュ済みの出力の登録は行わない。
-- それ以外の想定している失敗は理由をログに出して`ExitFailure 1`にする。
check :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Options -> m ()
check options = do
  (plan, niks3) <- handle (report @MemoryFailure) do
    plan <- planEvaluation <$> readMemoryLimit <*> (fromIntegral <$> liftIO getNumProcessors)
    niks3 <- niks3Server <$> lookupEnv "NIKS3_SERVER_URL" <*> lookupEnv "NIKS3_AUTH_TOKEN_FILE"
    pure (plan, niks3)
  -- inputはどの出力にも共通なので、出力を処理する前に1回だけ登録する。
  -- ビルドが失敗してもinputは載るように先に行う。
  -- inputの登録は属性のビルドとは関わらないので、`--dry-run`の時も行う。
  -- 登録は付随的な処理なので、失敗してもチェックは止めずに続けて、全ての出力を処理した後で失敗にする。
  -- niks3のサーバの一時的な障害でも評価とビルドの結果は確かめられて、登録の失敗も見落とされない。
  -- `nix flake archive`や`niks3 push`の終了コードやHTTPの例外もまとめて拾うために、`tryAny`を使う。
  inputsPushed <- case niks3 of
    Nothing -> pure True
    Just server ->
      tryAny (pushFlakeInputs server) >>= \case
        Right () -> pure True
        Left failure -> do
          logErrorN
            ( "flakeのinputの登録に失敗しました。チェックは続けます: "
                <> convert (displayException failure)
            )
          pure False
  for_ options.outputs \output -> do
    let fastBuild resultFile = do
          let arguments =
                fastBuildArguments
                  Invocation
                    { output
                    , system = currentSystem
                    , plan
                    , niks3
                    , resultFile
                    , extraArguments = options.extraArguments
                    }
          logInfoN ("チェックを実行します: " <> T.unwords ("nix-fast-build" : arguments))
          code <- runProcess (proc "nix-fast-build" (convert <$> arguments))
          unless (code == ExitSuccess) (throwM code)
    case niks3 of
      Nothing -> fastBuild Nothing
      Just _ | evaluatesOnly options.extraArguments -> do
        logInfoN "評価だけを行うので、キャッシュ済みの出力の登録は行いません"
        fastBuild Nothing
      Just server -> withSystemTempDirectory "dotfiles-check" \directory -> do
        let resultFile = directory </> "result.json"
        fastBuild (Just resultFile)
        handle (report @Niks3Failure) . handle (report @CachedOutputFailure) $
          pushCachedOutputs server resultFile
  unless inputsPushed do
    logErrorN "チェックは終わりましたが、flakeのinputの登録に失敗していたので失敗にします"
    throwM (ExitFailure 1)
 where
  report :: (Exception e, MonadLogger m, MonadThrow m) => e -> m a
  report failure = do
    logErrorN (convert (displayException failure))
    throwM (ExitFailure 1)

-- | 解釈すると同じ`Options`になるコマンドライン引数。
--
-- このプログラムを起動し直す時に、解釈した結果を渡すために使う。
optionsArguments :: Options -> [Text]
optionsArguments options =
  (("--" <>) . outputFlag <$> options.outputs)
    <> ["--" <> pushPublicFlag | options.pushPublic]
    <> (if null options.extraArguments then [] else "--" : options.extraArguments)

-- | `pushPublic`を有効にするコマンドライン引数の名前。先頭の`--`は含まない。
pushPublicFlag :: Text
pushPublicFlag = "push-public"

parserInfo :: ParserInfo Options
parserInfo =
  info
    (optionsParser <**> helper)
    (progDesc "Evaluate and build an output of this dotfiles flake with nix-fast-build")

optionsParser :: Parser Options
optionsParser =
  Options . selectOutputs
    <$> many (asum (outputParser <$> [minBound .. maxBound]))
    <*> switch
      ( long (convert pushPublicFlag)
          <> help
            ( "Push what is built, or already in the local store, to niks3-public"
                <> " with the API token decrypted from the sops secret."
                <> " Cached outputs missing from niks3-public are fetched from substituters first"
            )
      )
    <*> many
      ( strArgument
          ( metavar "NIX_FAST_BUILD_ARGUMENTS..."
              <> help "Arguments after -- are passed to nix-fast-build as they are"
          )
      )
 where
  outputParser output =
    flag'
      output
      ( long (convert (outputFlag output))
          <> help
            ( "Add the flake output "
                <> convert (outputName output)
                <> " to what is evaluated and built"
                <> (if output == Checks then " (default when no output is added)" else "")
            )
      )
