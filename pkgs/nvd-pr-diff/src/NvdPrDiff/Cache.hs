-- | バイナリキャッシュからクロージャの情報を集める。
--
-- 比べるトップレベルは、手元のストアへ取得せずに、キャッシュのnarinfoだけを読む。
-- seminarのクロージャはモデルのファイルを含んで100GiBを超えるので、
-- GitHubホステッドのランナへ取得するとディスクが足りなくなる。
-- narinfoだけなら、数千のパスのクロージャでも数秒で集まる。
--
-- そのため比べるトップレベルは、誰かがビルドしてキャッシュへ登録済みでなければならない。
-- 登録するのはセルフホステッドランナのCIである。
-- PRの側のCIは、このコマンドを呼ぶジョブより前に終わっている。
-- baseの側のCIはまだ動いていることがあるので、登録されるまで待つ。
module NvdPrDiff.Cache
  ( availabilityPolicy
  , decodeClosure
  , queryClosure
  ) where

import Himari
import NvdPrDiff.Closure (Closure, closureOf)
import NvdPrDiff.Failure (CacheFailure (..))
import NvdPrDiff.StorePath (StorePath, storePathText)

-- | キャッシュへ登録されるまで、合計で30分ほど待つ。
--
-- 最初は短い間隔で確かめて、間隔を30秒まで広げていく。
-- baseのブランチへのpushで動くCIは普段は数分で終わる。
-- それより長く待っても登録されないなら、CIが失敗しているか、CIの無いブランチがbaseである。
availabilityPolicy :: (MonadIO m) => RetryPolicyM m
availabilityPolicy =
  limitRetriesByCumulativeDelay 1800000000 (capDelay 30000000 (fullJitterBackoff 1000000))

-- | `nix path-info --recursive --json --json-format 1`の出力を読む。
decodeClosure :: (MonadThrow m) => StorePath -> LazyByteString -> m Closure
decodeClosure root =
  either (throwM . ClosureUnreadable root . convert) (closureOf root) . eitherDecode

-- | キャッシュから、storeパスのクロージャの情報を集める。
--
-- キャッシュにまだ無い時は、渡された待ち方で引き直す。
-- 途中のパスだけが無い時も失敗するので、登録の途中に当たっても引き直しで揃う。
--
-- `narinfo-cache-negative-ttl`を0にするのは、
-- 無かったという結果をNixが1時間覚えていて、登録された後も無いと答え続けるため。
-- JSONの形式を1に固定するのは、既定の形式が将来変わると予告されているため。
queryClosure
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => RetryPolicyM m -> Text -> StorePath -> m Closure
queryClosure policy cache root = do
  logInfoN ("クロージャの情報を集めます: " <> storePathText root)
  (code, out) <- retrying policy (const unavailable) (const query)
  unless (code == ExitSuccess) (throwM (ClosureUnavailable root code))
  decodeClosure root out
 where
  query =
    readProcessStdout
      ( proc
          "nix"
          [ "path-info"
          , "--store"
          , convert cache
          , "--option"
          , "narinfo-cache-negative-ttl"
          , "0"
          , "--recursive"
          , "--json"
          , "--json-format"
          , "1"
          , convert (storePathText root)
          ]
      )
  unavailable (code, _) = do
    let failed = code /= ExitSuccess
    when failed (logInfoN "キャッシュからまだ引けません")
    pure failed
