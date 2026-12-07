-- | 1つのstoreパスのクロージャの情報。
--
-- `nix path-info --recursive --json --json-format 1`の出力から組み立てる。
-- 中身のNARは要らず、narinfoにある大きさと参照だけで足りる。
module NvdPrDiff.Closure
  ( PathInfo (..)
  , Closure
  , closureOf
  , closurePaths
  , selectedPaths
  , diskUsage
  ) where

import Data.Map.Strict qualified as Map
import Himari
import NvdPrDiff.Failure (CacheFailure (..))
import NvdPrDiff.StorePath (StorePath, storePathName)

-- | クロージャの中の1つのパスの情報のうち、使う部分。
data PathInfo = PathInfo
  { narSize :: Integer
  -- ^ NARの大きさ。ディスク使用量として数える。
  , references :: [StorePath]
  -- ^ このパスが直接参照しているパス。自身を含むことがある。
  }
  deriving stock (Eq, Show)

instance FromJSON PathInfo where
  parseJSON = withObject "PathInfo" \o -> PathInfo <$> o .: "narSize" <*> o .: "references"

-- | 根のstoreパスと、そのクロージャの全てのパスの情報。
--
-- 根自身の情報が必ず入っている。
data Closure = Closure
  { root :: PathInfo
  , paths :: Map StorePath PathInfo
  }
  deriving stock (Eq, Show)

-- | 根のstoreパスと、クロージャの全てのパスの情報から組み立てる。
closureOf :: (MonadThrow m) => StorePath -> Map StorePath PathInfo -> m Closure
closureOf rootPath paths = case paths ^? ix rootPath of
  Just root -> pure Closure{root, paths}
  Nothing -> throwM (ClosureRootMissing rootPath)

-- | クロージャの全てのパス。根自身を含む。
closurePaths :: Closure -> [StorePath]
closurePaths closure = Map.keys closure.paths

-- | 明示的に選ばれているパス。
--
-- NixOSのトップレベルでは`environment.systemPackages`に並べたものにあたる。
-- nvdは根の`sw`というシンボリックリンクの先の参照を見る。
-- NixOSのトップレベルは`sw`を`system-path`という名前の`buildEnv`へ張るので、
-- ここでは中身を見る代わりに、根が参照する`system-path`の参照を取る。
-- `system-path`を参照していない根では、nvdと同じく根の参照をそのまま選ばれたものとする。
selectedPaths :: Closure -> [StorePath]
selectedPaths closure =
  maybe
    closure.root.references
    (.references)
    (find isSystemPath closure.root.references >>= \path -> closure.paths ^? ix path)
 where
  isSystemPath path = storePathName path == "system-path"

-- | クロージャ全体のディスク使用量。`nix path-info --closure-size`と同じく、NARの大きさの合計。
diskUsage :: Closure -> Integer
diskUsage closure = sum (fmap (.narSize) closure.paths)
