-- | 設定の適用。
module DotfilesInstall.Install
  ( install
  , installWith
  , mergeEnvironment
  ) where

import DotfilesInstall.LastCommit.Stage (withStagedLastCommit)
import DotfilesInstall.Platform (Platform (..))
import DotfilesInstall.SwitchCommand (SwitchCommand (..), commandLine, switchCommand)
import Himari
import System.Process.Typed qualified

-- | 指定のリポジトリのflakeの設定を、環境の種類に合ったコマンドで適用する。
--
-- NixOSではブートエントリのラベルに使うコミットの情報を、適用の間だけ注入する。
-- 適用のコマンドが失敗した時は、その終了コードを例外として投げる。
install
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> Platform -> m ()
install repository = installWith (execute repository) repository

-- | `install`の、適用のコマンドの走らせ方を外から渡す形。
--
-- 環境の種類ごとに注入するかどうかの分岐を、実際のコマンドを走らせずにテストするためにある。
installWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => (SwitchCommand -> m a)
  -> FilePath
  -> Platform
  -> m a
installWith run repository platform = case platform of
  NixOS _ -> withStagedLastCommit repository switch
  NixOnDroid -> switch
  Muse -> switch
  HomeManager _ -> switch
 where
  switch = run (switchCommand platform)

-- | 適用のコマンドを指定のリポジトリで走らせる。失敗したら終了コードを例外として投げる。
--
-- 環境変数はこのプロセスのものを引き継いで、コマンドが足すものだけを置き換える。
execute :: (MonadIO m, MonadLogger m, MonadThrow m) => FilePath -> SwitchCommand -> m ()
execute repository command = do
  logInfoN ("設定を適用します: " <> commandLine command)
  inherited <- getEnvironment
  code <-
    runProcess
      . setWorkingDir repository
      . System.Process.Typed.setEnv
        (mergeEnvironment (bimap convert convert <$> command.variables) inherited)
      $ proc (convert command.program) (convert <$> command.arguments)
  unless (code == ExitSuccess) (throwM code)

-- | 適用のコマンドに渡す環境変数。
--
-- 引き継いだ環境変数に、コマンドが足す環境変数を合わせる。
-- 同じ名前の変数はコマンドが足す値で置き換えて、重複させない。
mergeEnvironment
  :: [(String, String)]
  -- ^ コマンドが足す環境変数。
  -> [(String, String)]
  -- ^ 引き継いだ環境変数。
  -> [(String, String)]
mergeEnvironment variables inherited =
  variables <> filter ((`notElem` (fst <$> variables)) . fst) inherited
