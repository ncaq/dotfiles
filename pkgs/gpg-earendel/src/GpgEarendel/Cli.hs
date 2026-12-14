-- | コマンドライン引数の解釈と実行。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
--
-- まだ何をするかを決めていないので、引数を受け付けずに、何もできないことを伝えて終わる。
-- サブコマンドは、できることが決まってから足していく。
module GpgEarendel.Cli
  ( Operation (..)
  , run
  , parserInfo
  ) where

import Himari
import Options.Applicative

-- | 実行する操作。
data Operation
  = -- | まだ何もできないことを伝える。
    Unimplemented
  deriving stock (Eq, Show)

-- | コマンドライン引数を読んで実行する。
--
-- 引数が誤っている時は、使い方を標準エラー出力へ出して`ExitFailure 1`にする。
run :: (MonadIO m, MonadLogger m) => [String] -> m ()
run argv = do
  operation <- liftIO (handleParseResult (execParserPure defaultPrefs parserInfo argv))
  case operation of
    Unimplemented -> logWarnN "まだ何もできません"

parserInfo :: ParserInfo Operation
parserInfo =
  info
    (pure Unimplemented <**> helper)
    (progDesc "Help manage GnuPG keyrings")
