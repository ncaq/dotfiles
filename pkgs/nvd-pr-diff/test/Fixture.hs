-- | テストで使うstoreパスとクロージャの組み立て。
--
-- storeパスは`/nix/store/`を除いた`<ハッシュ>-<名前>`で書く。
-- ハッシュは区別が付けば足りるので、`a`のような短いものでよい。
module Fixture
  ( path
  , closure
  , system
  ) where

import Data.Map.Strict qualified as Map
import Himari
import NvdPrDiff.Closure (Closure, PathInfo (..), closureOf)
import NvdPrDiff.StorePath (StorePath, parseStorePath)

-- | `<ハッシュ>-<名前>`からstoreパスを作る。
path :: (MonadThrow m) => Text -> m StorePath
path base = parseStorePath ("/nix/store/" <> base)

-- | 根と、パスごとの大きさと参照から、クロージャを作る。
closure :: (MonadThrow m) => Text -> [(Text, Integer, [Text])] -> m Closure
closure root entries = do
  rootPath <- path root
  infos <- for entries \(base, narSize, references) ->
    (,) <$> path base <*> (PathInfo narSize <$> traverse path references)
  closureOf rootPath (Map.fromList infos)

-- | NixOSのトップレベルの形をしたクロージャを作る。
--
-- 1つ目の一覧は`system-path`が参照する、選ばれたパス。
-- 2つ目の一覧はトップレベルが直接参照する、選ばれていないパス。
-- トップレベルと`system-path`のハッシュには、渡した目印を使う。
-- どのパスも大きさは1にする。
system :: (MonadThrow m) => Text -> [Text] -> [Text] -> m Closure
system tag selected others =
  closure
    top
    ( [(top, 1, sw : others), (sw, 1, selected)]
        <> [(base, 1, []) | base <- selected <> others]
    )
 where
  top = tag <> "-nixos-system-test-1"
  sw = tag <> "-system-path"
