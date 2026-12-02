-- | コマンドライン引数の解釈と、結果の終了コードへの変換。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
module GitRepoSubscribe.Cli
  ( run
  ) where

import GitRepoSubscribe.Completion (completionExitCode)
import GitRepoSubscribe.Config (Config (..), loadConfig)
import GitRepoSubscribe.Failure (ConfigError)
import GitRepoSubscribe.SubscribeAll (subscribeAll)
import Himari
import Options.Applicative

-- | コマンドライン引数。
data Options = Options
  { resolveTimeout :: Maybe Int
  -- ^ 名前解決を待つ秒数。
  , configFile :: FilePath
  }

-- | コマンドライン引数を受けて、設定ファイルに書かれた全てのリポジトリを並列に購読する。
--
-- 安全に更新できなかったリポジトリは、警告を出して成功として扱う。
-- 一時的な通信の不調などで呼び出し側の処理全体を止めないためである。
--
-- 失敗したリポジトリがあっても他の購読は続けて、全てを終えてから`ExitFailure 1`で終わる。
-- systemdのユニットとして動かす時に、失敗をユニットの状態として残すためである。
-- 設定ファイルが誤っている時は、理由をログに出して何も購読せずに`ExitFailure 1`で終わる。
-- 引数が誤っている時は、使い方を標準エラー出力へ出して`ExitFailure 1`で終わる。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [String] -> m ()
run argv = do
  options <-
    liftIO . handleParseResult $
      execParserPure defaultPrefs parserInfo argv
  config <- handle reportConfig (loadConfig options.configFile)
  code <- completionExitCode <$> subscribeAll options.resolveTimeout config.repositories
  unless (code == ExitSuccess) (throwM code)
 where
  reportConfig :: (MonadLogger m, MonadThrow m) => ConfigError -> m a
  reportConfig failure = do
    logErrorN (convert (displayException failure))
    throwM (ExitFailure 1)

parserInfo :: ParserInfo Options
parserInfo =
  info
    (optionsParser <**> helper)
    (progDesc "Clone and safely update the Git repositories listed in a configuration file")

optionsParser :: Parser Options
optionsParser =
  Options
    <$> optional
      ( option
          (eitherReader parseSeconds)
          ( long "resolve-timeout"
              <> metavar "SECONDS"
              <> help "Wait up to SECONDS for each remote host name to resolve before subscribing"
          )
      )
    <*> strArgument
      ( metavar "CONFIG"
          <> help "JSON file mapping repository names to their URL, path, and partialCloneFilter"
      )

-- | 待つ秒数として、マイクロ秒に直しても`Int`に収まる、負でない整数を受け付ける。
parseSeconds :: String -> Either String Int
parseSeconds raw = case readMay raw of
  Just seconds | 0 <= seconds && seconds <= maxBound `div` 1000000 -> Right seconds
  _ -> Left ("expected a non-negative number of seconds, got " <> raw)
