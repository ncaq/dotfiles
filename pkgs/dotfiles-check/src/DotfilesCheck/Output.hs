-- | 評価してビルドするflakeの出力。
module DotfilesCheck.Output
  ( Output (..)
  , outputName
  , outputFlag
  , outputArguments
  , selectOutputs
  ) where

import Himari

data Output
  = -- | ホストの構成を評価するだけに留めた、手元向けの軽いもの。
    Checks
  | -- | ホストの構成のビルドとブートテストまで含めたもの。CIが1回で処理する。
    CiJobs
  | -- | Nix-on-Droidの実機で使うもの。CIのaarch64-linuxのランナがビルドする。
    NixOnDroidJobs
  deriving stock (Bounded, Enum, Eq, Ord, Show)

-- | `flake.nix`での出力の名前。
outputName :: Output -> Text
outputName = \case
  Checks -> "checks"
  CiJobs -> "ciJobs"
  NixOnDroidJobs -> "nixOnDroidJobs"

-- | その出力を処理に加えるコマンドライン引数の名前。先頭の`--`は含まない。
outputFlag :: Output -> Text
outputFlag = \case
  Checks -> "checks"
  CiJobs -> "ci-jobs"
  NixOnDroidJobs -> "nix-on-droid-jobs"

-- | その出力を評価するために、`nix-fast-build`へ必ず渡す引数。
--
-- Nix-on-Droidの構成の評価は`builtins.storePath`を使うので`--impure`が要る。
outputArguments :: Output -> [Text]
outputArguments = \case
  Checks -> []
  CiJobs -> []
  NixOnDroidJobs -> ["--impure"]

-- | コマンドライン引数で加えられた出力から、処理する出力を決める。
--
-- 何も加えられていない時は、手元向けの軽い`Checks`だけにする。
-- `CiJobs`は`Checks`の評価だけのチェックを実際のビルドで置き換えたものなので、
-- 他の出力を加えた時に`Checks`を勝手には足さない。
-- 同じ出力を重ねて加えても1回だけ処理して、順番は引数の順ではなく定義の順にする。
selectOutputs :: [Output] -> [Output]
selectOutputs = \case
  [] -> [Checks]
  outputs -> filter (`elem` outputs) [minBound .. maxBound]
