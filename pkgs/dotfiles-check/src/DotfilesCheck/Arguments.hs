-- | `nix-fast-build`へ渡す引数の組み立て。
module DotfilesCheck.Arguments
  ( Invocation (..)
  , fastBuildArguments
  , niks3Server
  , evaluatesOnly
  ) where

import DotfilesCheck.Output (Output, outputArguments, outputName)
import DotfilesCheck.Plan (Plan (..))
import Himari

data Invocation = Invocation
  { output :: Output
  , system :: Text
  -- ^ 評価するNixのsystem。
  , plan :: Plan
  , niks3 :: Maybe Text
  -- ^ ビルドしたものを登録するniks3のサーバのURL。登録しない時は`Nothing`。
  , resultFile :: Maybe FilePath
  -- ^ `nix-fast-build`に結果を書き出させるファイル。書き出させない時は`Nothing`。
  , extraArguments :: [Text]
  -- ^ `nix-fast-build`へそのまま渡す追加の引数。
  }
  deriving stock (Eq, Show)

-- | `nix-fast-build`の引数。flakeは作業ディレクトリのものを指す。
fastBuildArguments :: Invocation -> [Text]
fastBuildArguments invocation =
  [ "--flake"
  , -- 評価するのは今のマシンのシステムの分だけにする。
    -- `nix-fast-build`は既定では出力の全システムを評価するが、
    -- flakeのinputの`dot-xmonad`が使う`callCabal2nix`のようなIFDは、
    -- 評価するだけで対象のシステムのderivationをビルドするので、
    -- そのシステムを実行できないマシンでは評価が失敗する。
    -- ビルドされるのは元から今のシステムの分だけなので、評価も同じ範囲に揃える。
    ".#" <> outputName invocation.output <> "." <> invocation.system
  , -- `--eval-workers`は評価のワーカ数で、
    -- `--eval-max-memory-size`はワーカ1つあたりの取り分である。
    -- `nix-eval-jobs`は2.35.3から、ワーカ数とこの値の積を全ワーカの合計の予算として扱う。
    -- 予算に空きがある間だけ次の属性を割り振り、
    -- 属性を1つ評価し終えたワーカが取り分を超えていたら、ワーカを作り直す。
    -- それでも合計が予算を超えたら、一番大きいワーカを止めて、その属性を単独で評価し直す。
    -- 単独でも予算に収まらない属性は評価エラーになるので、
    -- 予算には一番重いホストの構成を単独で評価できる大きさが要る。
    -- 実測では、予算が約4GiBだと`boot-test-seminar`などが評価エラーになり、
    -- 約8GiBだと通るが、評価し直しが起きて時間が倍になった。
    "--eval-workers"
  , convert (show invocation.plan.workers)
  , "--eval-max-memory-size"
  , convert (show invocation.plan.maxMemoryMib)
  , -- ローカルのストアかバイナリキャッシュに出力が既にあるものを、
    -- ビルドもダウンロードもせずに飛ばす。
    "--skip-cached"
  ]
    -- `--niks3-server`は属性の出力を、
    -- `--push-build-closure`は途中でビルドしたderivationの出力も、ビルドが終わるたびに登録する。
    -- `post-build-hook`が登録するのと同じ範囲である。
    -- `post-build-hook`と違って、登録に失敗すると`nix-fast-build`も失敗する。
    -- `--skip-cached`で飛ばした属性は登録されないので、
    -- `--result-file`に書き出させた結果から`DotfilesCheck.CachedOutput`が後で登録する。
    <> foldMap (\server -> ["--niks3-server", server, "--push-build-closure"]) invocation.niks3
    <> foldMap (\file -> ["--result-file", convert file]) invocation.resultFile
    <> outputArguments invocation.output
    <> invocation.extraArguments

-- | 環境変数`NIKS3_SERVER_URL`と`NIKS3_AUTH_TOKEN_FILE`の値から、登録先のniks3のサーバを決める。
--
-- nix-daemonがランナのユーザを信頼している時は、
-- `ncaq/nix-composite-action`が設定する`post-build-hook`がビルドのたびに登録するので、ここでは登録しない。
-- セルフホステッドランナはホストのnix-daemonから信頼されていないので、`post-build-hook`を使えない。
-- その時はアクションが、明示的に登録するための宛先とトークンのファイルを、
-- `niks3`が読むこれらの環境変数で渡してくる。
-- 両方が空ではない値で渡された時だけ、`nix-fast-build`にビルドしたものを登録させる。
niks3Server :: Maybe String -> Maybe String -> Maybe Text
niks3Server serverUrl authTokenFile = do
  url <- mfilter (not . null) serverUrl
  _ <- mfilter (not . null) authTokenFile
  pure (convert url)

-- | `nix-fast-build`へそのまま渡す追加の引数で、評価だけを行うか。
--
-- 評価だけの時も、評価の途中のIFDはビルドや取得をするが、
-- 属性の出力はビルドも取得もしない。
-- なので属性の出力を取得して登録する後処理は行わない。
evaluatesOnly :: [Text] -> Bool
evaluatesOnly = elem "--dry-run"
