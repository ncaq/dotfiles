-- | コマンドライン引数の解釈と実行。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
module GpgEarendel.Cli
  ( Operation (..)
  , CliError (..)
  , run
  , parserInfo
  ) where

import GpgEarendel.Gpg (loadVerifiers, readKeyring)
import GpgEarendel.Json (encodeKeyring, jsonPath)
import Himari
import Options.Applicative

-- | 実行する操作。
data Operation
  = -- | 公開鍵のファイルを読んで、隣にJSONを書き出す。
    -- 前の引数は、署名を検証するためだけに使う公開鍵のファイル。
    Json [FilePath] FilePath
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
    Json verifiers path -> do
      output <- maybe (throwM (SameOutputPath path)) pure (jsonPath path)
      keyring <- loadVerifiers verifiers >>= (`readKeyring` path)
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
            ( Json
                <$> many
                  ( strOption
                      ( long "verify-with"
                          <> metavar "KEY_FILE"
                          <> help
                            ( "Public key file used only to verify signatures in FILE, "
                                <> "such as certifications by another primary key. Can be repeated"
                            )
                      )
                  )
                <*> strArgument (metavar "FILE" <> help "Public key file such as key/foo.asc")
            )
            (progDesc "Write the public keys in FILE as JSON next to it")
        )
    )
