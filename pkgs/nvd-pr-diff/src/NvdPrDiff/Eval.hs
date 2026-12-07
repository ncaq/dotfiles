-- | 比べるコミットを決めて、そのトップレベルのstoreパスを評価で求める。
--
-- 求めるのはstoreパスだけで、ビルドも取得もしない。
-- クロージャの情報は`NvdPrDiff.Cache`がキャッシュから集める。
--
-- 評価は作業ツリーではなく、コミットを指定したflakeの参照で行う。
-- 求めたstoreパスが、セルフホステッドランナのCIがキャッシュへ登録したものと一致しなければならないため。
-- 作業ツリーを評価すると、Nixは作業ツリーにあるファイルの中身を読む。
-- Git LFSで管理しているファイルは、作業ツリーで実体に展開されているかで中身が変わり、
-- それを参照するderivationのstoreパスも変わる。
-- CIの作業ツリーはポインタのままなので、コミットのオブジェクトから読むのと同じ中身になる。
--
-- 手元で動かす時は、同じコミットの作業ツリーを先に評価していると結果が食い違うことがある。
-- Nixは取得したソースをコミットに対して覚えるので、
-- LFSの実体を展開した作業ツリーを評価した後は、コミットを指定してもその中身が使われる。
-- その時は`XDG_CACHE_HOME`を空のディレクトリへ向けて動かす。
--
-- 2つの評価は並べずに順に走らせる。
-- seminarの評価は1つで6GiBから7GiBほど使うので、
-- 並べるとメモリが16GBのGitHubホステッドのランナでは足りなくなり得る。
-- 進捗は標準エラー出力をそのまま継いでCIのログへ流す。
module NvdPrDiff.Eval
  ( repositoryRoot
  , fetchBase
  , resolveRevision
  , evalToplevel
  ) where

import Data.Text (strip)
import Himari
import NvdPrDiff.Failure (EvalFailure (..))
import NvdPrDiff.Side (Side, describe)
import NvdPrDiff.StorePath (StorePath, parseStorePath)

-- | gitを呼んで、終了コードと、前後の空白を除いた標準出力を返す。
git :: (MonadIO m) => [Text] -> m (ExitCode, Text)
git arguments =
  over _2 (strip . convert) <$> readProcessStdout (proc "git" (fmap convert arguments))

-- | 今いるリポジトリのルート。
repositoryRoot :: (MonadIO m, MonadThrow m) => m Text
repositoryRoot = do
  (code, root) <- git ["rev-parse", "--show-toplevel"]
  unless (code == ExitSuccess) (throwM (RepositoryUnresolved code))
  pure root

-- | ベースブランチの先頭を`origin`から取ってきて、そのリモート追跡ブランチの名前を返す。
--
-- GitHub Actionsのcheckoutは浅いので、ベースブランチのコミットを持っていない。
-- 浅いリポジトリでは先頭のコミットだけを取る。
-- 深さを指定しないと、手元に無い履歴を全て取ってしまう。
-- 浅くないリポジトリで深さを指定すると、そのリポジトリを浅くしてしまうので指定しない。
--
-- 取得はprivateなリポジトリで失敗することがあるが、
-- 手元に既にあれば足りるので、記録だけして続ける。
fetchBase :: (MonadIO m, MonadLogger m) => Text -> m Text
fetchBase baseRef = do
  (_, shallow) <- git ["rev-parse", "--is-shallow-repository"]
  (fetched, _) <-
    git
      ( ["fetch", "--no-tags"]
          <> ["--depth=1" | shallow == "true"]
          <> ["origin", "+refs/heads/" <> baseRef <> ":" <> remoteRef]
      )
  unless (fetched == ExitSuccess) $
    logWarnN
      ("origin/" <> baseRef <> "を取得できなかったので手元の参照を使います: " <> convert (show fetched))
  pure remoteRef
 where
  remoteRef = "refs/remotes/origin/" <> baseRef

-- | 参照をコミットのハッシュに解決する。
resolveRevision :: (MonadIO m, MonadThrow m) => Text -> m Text
resolveRevision ref = do
  (code, revision) <- git ["rev-parse", "--verify", "--quiet", ref <> "^{commit}"]
  unless (code == ExitSuccess) (throwM (RevisionUnresolved ref code))
  pure revision

-- | 指定のコミットでホストのトップレベルを評価して、そのstoreパスを返す。
--
-- `shallow=1`は浅いリポジトリを読むのに要る。
-- 浅くないリポジトリに付けても、flakeの`revCount`が無くなるだけで結果は変わらない。
evalToplevel
  :: (MonadIO m, MonadLogger m, MonadThrow m) => Side -> Text -> Text -> Text -> m StorePath
evalToplevel side repository revision host = do
  logInfoN (describe side <> "を評価します: " <> revision)
  (code, out) <- readProcessStdout (proc "nix" ["eval", "--raw", convert reference])
  unless (code == ExitSuccess) (throwM (EvalFailed side code))
  parseStorePath (strip (convert out))
 where
  reference =
    mconcat
      [ "git+file://"
      , repository
      , "?rev="
      , revision
      , "&shallow=1#nixosConfigurations.\""
      , host
      , "\".config.system.build.toplevel.outPath"
      ]
