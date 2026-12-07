-- | 2つのクロージャを比べて差分にする。
--
-- 判定はnvdの`run_diff`と`print_packages`と同じにしている。
-- nvdは手元のストアにある実体しか比べられないので、
-- キャッシュのnarinfoだけで比べるために同じ判定をここに持つ。
--
-- storeパスの名前をパッケージ名とバージョンに分けて、パッケージ名ごとにバージョンの並びを比べる。
--
-- * 両方にあってバージョンの並びが違えば、バージョンの変化。
-- * 両方にあってバージョンの並びが同じで、選ばれているかだけが違えば、選択状態の変化。
-- * 片方にしか無ければ、追加か削除。
--
-- 同じバージョンで中身だけが違うパスは、どの一覧にも出ない。
-- クロージャの大きさの行の、増えたパスと減ったパスの数にだけ現れる。
module NvdPrDiff.Diff
  ( diffClosures
  ) where

import Data.List.NonEmpty qualified as NE
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Himari
import NvdPrDiff.Closure (Closure, closurePaths, diskUsage, selectedPaths)
import NvdPrDiff.PackageName (splitVersion)
import NvdPrDiff.Report
import NvdPrDiff.StorePath (StorePath, storePathName)
import NvdPrDiff.VersionChunk (VersionChunk, versionChunks)

-- | storeパス1つ分のバージョン。
data Entry = Entry
  { text :: Maybe Text
  -- ^ 表示するバージョンの文字列。
  , chunks :: [VersionChunk]
  -- ^ 順序と等しさを決める塊の並び。
  }

-- | パッケージ名ごとの、バージョンの昇順の並び。
type Packages = Map Text (NonEmpty Entry)

-- | storeパスをパッケージ名ごとにまとめる。
packagesOf :: [StorePath] -> Packages
packagesOf paths =
  NE.sortWith (.chunks)
    <$> Map.fromListWith
      (flip (<>))
      [ (name, pure Entry{text, chunks = versionChunks (fold text)})
      | path <- paths
      , let (name, text) = splitVersion (storePathName path)
      ]

-- | 比較元と比較先のクロージャから差分を求める。
--
-- 各区分の中はパッケージ名の順に並べる。
diffClosures :: Closure -> Closure -> Report
diffClosures old new =
  Report
    { sections =
        filter
          (not . null . (.packages))
          [ Section{kind = VersionChanges, packages = listed versionChange changed}
          , Section{kind = SelectionStateChanges, packages = listed (single Changed) reselected}
          , Section
              { kind = AddedPackages
              , packages = listed (single Added) (newPackages Map.\\ oldPackages)
              }
          , Section
              { kind = RemovedPackages
              , packages = listed (single Removed) (oldPackages Map.\\ newPackages)
              }
          ]
    , closure =
        ClosureSize
          { before = Set.size oldPaths
          , after = Set.size newPaths
          , added = Set.size (newPaths Set.\\ oldPaths)
          , removed = Set.size (oldPaths Set.\\ newPaths)
          , diskUsage = diskUsage new - diskUsage old
          }
    }
 where
  oldPaths = Set.fromList (closurePaths old)
  newPaths = Set.fromList (closurePaths new)
  oldPackages = packagesOf (closurePaths old)
  newPackages = packagesOf (closurePaths new)
  oldSelected = Map.keysSet (packagesOf (selectedPaths old))
  newSelected = Map.keysSet (packagesOf (selectedPaths new))
  -- 両方にあるパッケージを、バージョンの並びが同じものと違うものに分ける。
  (unchanged, changed) =
    Map.partition
      (\(before, after) -> fmap (.chunks) before == fmap (.chunks) after)
      (Map.intersectionWith (,) oldPackages newPackages)
  reselected =
    Map.filterWithKey
      (\name _ -> Set.member name oldSelected /= Set.member name newSelected)
      (fmap fst unchanged)
  listed package = Map.elems . Map.mapWithKey package
  selectionOf name = case (Set.member name oldSelected, Set.member name newSelected) of
    (True, True) -> Selected
    (False, False) -> Unselected
    (False, True) -> NewlySelected
    (True, False) -> NewlyUnselected
  versionChange name (before, after) =
    Package
      { install = movement before after
      , selection = selectionOf name
      , name
      , before = counted before
      , after = Just (counted after)
      }
  single install name versions =
    Package{install, selection = selectionOf name, name, before = counted versions, after = Nothing}

-- | バージョンの並びがどちらへ動いたか。
--
-- 比較元の最大が比較先の最小より小さければ上がった、
-- 比較元の最小が比較先の最大より大きければ下がったとする。
-- 範囲が重なる時はどちらとも言えない。
movement :: NonEmpty Entry -> NonEmpty Entry -> InstallState
movement before after
  | (NE.last before).chunks < (NE.head after).chunks = Upgraded
  | (NE.head before).chunks > (NE.last after).chunks = Downgraded
  | otherwise = Changed

-- | 昇順のバージョンの並びを、同じバージョンが続く分をまとめた表示にする。
--
-- 同じかどうかは塊の並びで決めるので、まとめた中に文字列の違うものが混ざることがある。
-- その時はnvdと同じく最後のものの文字列を出す。
counted :: NonEmpty Entry -> NonEmpty Version
counted =
  fmap (\run -> Version{label = (NE.last run).text, count = length run}) . NE.groupWith1 (.chunks)
