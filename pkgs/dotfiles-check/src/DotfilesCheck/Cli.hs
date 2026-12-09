-- | コマンドライン引数の解釈と、失敗の終了コードへの変換。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
module DotfilesCheck.Cli
  ( Options (..)
  , parserInfo
  , run
  ) where

import Data.Text qualified as T
import DotfilesCheck.Arguments (Invocation (..), fastBuildArguments, niks3Server)
import DotfilesCheck.Failure (MemoryFailure)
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
  , extraArguments :: [Text]
  -- ^ `--`より後ろの、`nix-fast-build`へそのまま渡す引数。
  }
  deriving stock (Eq, Show)

-- | 今のマシンを調べて、作業ディレクトリのflakeの出力を`nix-fast-build`で評価してビルドする。
--
-- `nix-fast-build`は1回に1つの出力しか受け取らないので、出力ごとに順に起動する。
-- 失敗した時は、説明は`nix-fast-build`自身が既に出しているので、
-- 残りの出力を処理せずに、その終了コードをそのまま伝える。
-- それ以外の想定している失敗は理由をログに出して`ExitFailure 1`にする。
-- 引数が誤っている時は、使い方を標準エラー出力へ出して`ExitFailure 1`にする。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [String] -> m ()
run args = do
  options <- liftIO . handleParseResult $ execParserPure defaultPrefs parserInfo args
  (plan, niks3) <- handle report do
    plan <- planEvaluation <$> readMemoryLimit <*> (fromIntegral <$> liftIO getNumProcessors)
    niks3 <- niks3Server <$> lookupEnv "NIKS3_SERVER_URL" <*> lookupEnv "NIKS3_AUTH_TOKEN_FILE"
    pure (plan, niks3)
  for_ options.outputs \output -> do
    let arguments =
          fastBuildArguments
            Invocation
              { output
              , system = currentSystem
              , plan
              , niks3
              , extraArguments = options.extraArguments
              }
    logInfoN ("チェックを実行します: " <> T.unwords ("nix-fast-build" : arguments))
    code <- runProcess (proc "nix-fast-build" (convert <$> arguments))
    unless (code == ExitSuccess) (throwM code)
 where
  report :: (MonadLogger m, MonadThrow m) => MemoryFailure -> m a
  report failure = do
    logErrorN (convert (displayException failure))
    throwM (ExitFailure 1)

parserInfo :: ParserInfo Options
parserInfo =
  info
    (optionsParser <**> helper)
    (progDesc "Evaluate and build an output of this dotfiles flake with nix-fast-build")

optionsParser :: Parser Options
optionsParser =
  Options . selectOutputs
    <$> many (asum (outputParser <$> [minBound .. maxBound]))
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
