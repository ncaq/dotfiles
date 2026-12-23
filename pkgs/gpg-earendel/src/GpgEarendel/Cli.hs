-- | コマンドライン引数の解釈と実行。
module GpgEarendel.Cli
  ( Operation (..)
  , CliError (..)
  , run
  , parserInfo
  ) where

import GpgEarendel.Export (ExportOptions (..), export)
import GpgEarendel.Gpg (loadVerifiers, readKeyring)
import GpgEarendel.Issue (IssueOptions (..), issue)
import GpgEarendel.Json (encodeKeyring, jsonPath)
import GpgEarendel.Lock (withGlobalLock)
import GpgEarendel.Publish (PublishOptions (..), publish)
import GpgEarendel.Subkey
  ( Capability (..)
  , algorithmArgument
  , defaultAlgorithm
  , defaultExpiration
  , expirationArgument
  , parseAlgorithm
  , parseExpiration
  )
import Himari
import Options.Applicative

data Operation
  = -- | 前の引数は署名を検証するためだけに使う公開鍵のファイルで、後の引数は読む公開鍵のファイル。
    Json [FilePath] FilePath
  | Issue IssueOptions
  | Export ExportOptions
  | Publish PublishOptions
  deriving stock (Eq, Show)

newtype CliError
  = SameOutputPath FilePath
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
    Issue options -> withGlobalLock (issue options)
    Export options -> withGlobalLock (export options)
    Publish options -> withGlobalLock (publish options)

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
                <$> verifiersOption
                <*> strArgument (metavar "FILE" <> help "Public key file such as key/foo.asc")
            )
            (progDesc "Write the public keys in FILE as JSON next to it")
        )
        <> command
          "issue"
          ( info
              (Issue <$> issueParser)
              ( progDesc
                  ( "Add subkeys in the keyring that holds the primary secret key, "
                      <> "assign them to a holder, and update FILE, its JSON and holders.json"
                  )
              )
          )
        <> command
          "export"
          ( info
              (Export <$> exportParser)
              (progDesc "Write the secret subkeys that a holder has in holders.json to a file")
          )
        <> command
          "publish"
          ( info
              (Publish <$> publishParser)
              ( progDesc
                  ( "Send every public key declared in FILE to every destination declared for it, "
                      <> "skipping destinations that already have everything"
                  )
              )
          )
    )

publishParser :: Parser PublishOptions
publishParser = do
  dryRun <-
    switch
      (long "dry-run" <> help "Only report which destinations need an update, without sending")
  declaration <-
    strArgument
      ( metavar "FILE"
          <> help "File that declares certificates and destinations such as key/certificates.json"
      )
  pure PublishOptions{dryRun, declaration}

issueParser :: Parser IssueOptions
issueParser = do
  home <- homeOption
  holder <- holderOption
  capabilities <-
    many
      ( option
          capabilityReader
          ( long "capability"
              <> metavar "sign|auth"
              <> help
                ( "Issue a new subkey with this capability. "
                    <> "Each one becomes a separate subkey. Can be repeated"
                )
          )
      )
  withEncrypt <-
    switch
      ( long "with-encrypt"
          <> help "Also assign every unrevoked encryption subkey, shared by all holders"
      )
  createHolder <-
    switch (long "create-holder" <> help "Add the holder to holders.json if it is not there yet")
  adopt <-
    many
      ( strOption
          ( long "adopt"
              <> metavar "FINGERPRINT"
              <> help
                ( "Assign this existing subkey to the holder instead of issuing a new one, "
                    <> "such as one left by an interrupted run. Can be repeated"
                )
          )
      )
  algorithm <-
    option
      (maybeReader (parseAlgorithm . convert))
      ( long "algorithm"
          <> metavar "ALGORITHM"
          <> value defaultAlgorithm
          <> showDefaultWith algorithmArgument
          <> help "Algorithm of the new subkeys"
      )
  expiration <-
    option
      (maybeReader (parseExpiration . convert))
      ( long "expire"
          <> metavar "EXPIRE"
          <> value defaultExpiration
          <> showDefaultWith expirationArgument
          <> help "Expiration of the new subkeys, in the form gpg accepts, such as 2y or 2028-12-31"
      )
  output <-
    optional
      ( strOption
          ( long "output"
              <> metavar "SECRET_FILE"
              <> help "Also write the secret subkeys of the holder to this file, as export does"
          )
      )
  pinentry <- pinentryOption
  verifiers <- verifiersOption
  holdersFile <- holdersFileOption
  publicKey <- publicKeyArgument
  pure IssueOptions{..}

exportParser :: Parser ExportOptions
exportParser = do
  home <- homeOption
  holder <- holderOption
  output <-
    strOption
      ( long "output"
          <> metavar "SECRET_FILE"
          <> help "File to write the secret subkeys to. Must not exist"
      )
  pinentry <- pinentryOption
  holdersFile <- holdersFileOption
  publicKey <- publicKeyArgument
  pure ExportOptions{..}

capabilityReader :: ReadM Capability
capabilityReader =
  maybeReader \case
    "sign" -> Just Sign
    "auth" -> Just Authenticate
    _ -> Nothing

verifiersOption :: Parser [FilePath]
verifiersOption =
  many
    ( strOption
        ( long "verify-with"
            <> metavar "KEY_FILE"
            <> help
              ( "Public key file used only to verify signatures in FILE, "
                  <> "such as certifications by another primary key. Can be repeated"
              )
        )
    )

homeOption :: Parser FilePath
homeOption =
  strOption
    ( long "homedir"
        <> metavar "DIR"
        <> help "GnuPG home directory that holds the primary secret key, such as one on a USB drive"
    )

holderOption :: Parser Text
holderOption =
  strOption (long "holder" <> metavar "NAME" <> help "Name of the holder in holders.json")

pinentryOption :: Parser (Maybe FilePath)
pinentryOption =
  optional
    ( strOption
        ( long "pinentry"
            <> metavar "PROGRAM"
            <> help
              ( "Pinentry program that asks the passphrase of the primary key. "
                  <> "Defaults to pinentry-qt with a display and pinentry-curses without"
              )
        )
    )

holdersFileOption :: Parser (Maybe FilePath)
holdersFileOption =
  optional
    ( strOption
        ( long "holders"
            <> metavar "HOLDERS_FILE"
            <> help "Path of holders.json. Defaults to the one next to FILE"
        )
    )

publicKeyArgument :: Parser FilePath
publicKeyArgument =
  strArgument (metavar "FILE" <> help "Public key file of the certificate such as key/foo.asc")
