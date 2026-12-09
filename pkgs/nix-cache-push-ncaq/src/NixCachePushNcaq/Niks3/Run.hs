-- | `niks3-run-ncaq`の、設定の読み取りから終了まで。
--
-- sopsで暗号化されたシークレットファイルからAPIトークンを復号して、
-- `niks3`が読む環境変数を足して、渡されたコマンドを実行する。
-- `nix-fast-build`のように、自分で`niks3 push`を呼ぶコマンドに登録させるために使う。
--
-- `app/niks3-run-ncaq/Main.hs`は環境を用意してここを呼ぶだけにする。
module NixCachePushNcaq.Niks3.Run
  ( Launcher (..)
  , systemLauncher
  , run
  , runWith
  ) where

import Himari
import NixCachePushNcaq.Failure (ConfigFailure (..))
import NixCachePushNcaq.Niks3.Config (Config (..), configFrom)
import NixCachePushNcaq.Niks3.ServerUrl (ServerUrl (..))
import NixCachePushNcaq.Niks3.TokenFile (systemTokenDirectory, withTokenFile)
import NixCachePushNcaq.Process (runWithVariables)
import NixCachePushNcaq.Report (finish)
import NixCachePushNcaq.Secrets (authTokenFrom)
import NixCachePushNcaq.Signal (withTerminationAsExit)
import NixCachePushNcaq.Sops (Sops, systemSops)
import NixCachePushNcaq.Variable (processVariables)

-- | 渡されたコマンドの起動。
--
-- 起動を値として持つのは、テストで実際のコマンドを動かさずに済ませるためである。
newtype Launcher m = Launcher
  { launch :: [(String, String)] -> String -> [String] -> m ExitCode
  -- ^ 環境変数を足して、コマンドを引数と共に実行する。
  }

-- | PATHからコマンドを探して実行する。
systemLauncher :: (MonadIO m) => Launcher m
systemLauncher =
  Launcher{launch = \variables command args -> runWithVariables variables (proc command args)}

-- | プロセスの環境変数を設定として、実際の`sops`で復号して、引数のコマンドを実行する。
--
-- SIGTERMやSIGHUPで止められた時にも、コマンドを止めて、認証トークンの一時ファイルを消す。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [String] -> m ()
run args = withTerminationAsExit do
  lookupVariable <- processVariables
  runWith systemSops systemLauncher systemTokenDirectory lookupVariable args

-- | コマンドの呼び出しと、一時ファイルの置き場所を選ぶ処理と、環境変数を引く関数を受け取って実行する。
--
-- 引数の先頭が実行するコマンドで、残りがその引数である。
-- 引数が無ければ、復号する前に`MissingCommand`を投げる。
--
-- コマンドには`niks3`が読む2つの環境変数を足す。
--
-- * `NIKS3_SERVER_URL`: niks3サーバのURL。
-- * `NIKS3_AUTH_TOKEN_FILE`: 認証トークンを書いた一時ファイルのパス。
--
-- トークンそのものは環境変数に入れない。
-- コマンドの子孫のプロセス全てへ引き継がれて、`/proc`からも読めるようになる。
-- 一時ファイルの扱いは`withTokenFile`に書いてある。
--
-- 終了の仕方は`finish`に書いてある。
runWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Sops m
  -> Launcher m
  -> (Maybe FilePath -> m FilePath)
  -> (Text -> Maybe Text)
  -> [String]
  -> m ()
runWith sops launcher selectDirectory lookupVariable args = finish do
  config <- configFrom lookupVariable
  (command, commandArgs) <- case args of
    [] -> throwM MissingCommand
    command : commandArgs -> pure (command, commandArgs)
  directory <- selectDirectory config.runtimeDirectory
  token <- authTokenFrom sops "api_token" config.secretsFile
  let ServerUrl url = config.serverUrl
  withTokenFile directory token \tokenFile ->
    launcher.launch
      [("NIKS3_SERVER_URL", convert url), ("NIKS3_AUTH_TOKEN_FILE", tokenFile)]
      command
      commandArgs
