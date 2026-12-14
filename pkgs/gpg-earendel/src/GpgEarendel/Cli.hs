-- | コマンドライン引数の解釈と実行。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
module GpgEarendel.Cli
  ( Operation (..)
  , CliError (..)
  , run
  , parserInfo
  ) where

import GpgEarendel.Gpg (readKeyring)
import GpgEarendel.Json (encodeKeyring, jsonPath)
import Himari
import Options.Applicative

-- | 実行する操作。
--
-- 操作が1つの間はhlintに従って`newtype`にしておく。
newtype Operation
  = -- | 公開鍵のファイルを読んで、隣にJSONを書き出す。
    Json FilePath
  deriving stock (Eq, Show)

newtype CliError
  = -- | 書き出す先が元のファイルと同じになる。
    SameOutputPath FilePath
  deriving stock (Eq, Show)

instance Exception CliError where
  displayException = \case
    SameOutputPath path -> path <> "は既にJSONなので、書き出すと上書きしてしまいます"

-- | コマンドライン引数を読んで実行する。
--
-- 引数が誤っている時は、使い方を標準エラー出力へ出して`ExitFailure 1`にする。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [String] -> m ()
run argv = do
  operation <- liftIO (handleParseResult (execParserPure defaultPrefs parserInfo argv))
  case operation of
    Json path -> do
      output <- maybe (throwM (SameOutputPath path)) pure (jsonPath path)
      keyring <- readKeyring path
      writeBinaryFile output (encodeKeyring keyring)
      logInfoN (convert output <> "を書き出しました")

parserInfo :: ParserInfo Operation
parserInfo =
  info
    (operationParser <**> helper)
    (progDesc "Help manage GnuPG keyrings")

operationParser :: Parser Operation
operationParser =
  hsubparser
    ( command
        "json"
        ( info
            (Json <$> strArgument (metavar "FILE" <> help "Public key file such as key/foo.asc"))
            (progDesc "Write the public keys in FILE as JSON next to it")
        )
    )
