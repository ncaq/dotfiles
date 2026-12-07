-- | 2つのクロージャの差分。
--
-- 区分と状態はnvdの`nvd diff`の表示に倣う。
--
-- > [U.]  #01  foo  1.0 -> 1.1, 1.2 x2
--
-- 状態の1文字目はクロージャの中でどう変わったか、2文字目は`environment.systemPackages`に選ばれているかで、
-- 対応表は'installStateCode'と'selectionStateCode'にある。
-- バージョンが複数ある時は`, `で並び、同じものが続く分は` xN`でまとまる。
-- 差分の求め方は`NvdPrDiff.Diff`に書いてある。
module NvdPrDiff.Report
  ( Report (..)
  , Section (..)
  , SectionKind (..)
  , Package (..)
  , InstallState (..)
  , installStateCode
  , SelectionState (..)
  , selectionStateCode
  , Version (..)
  , ClosureSize (..)
  ) where

import Himari

-- | 差分の全体。
data Report = Report
  { sections :: [Section]
  -- ^ 変化の種類ごとの一覧。何も変わっていなければ空。
  , closure :: ClosureSize
  }
  deriving stock (Eq, Show)

-- | 変化の種類1つ分の一覧。
data Section = Section
  { kind :: SectionKind
  , packages :: [Package]
  }
  deriving stock (Eq, Show)

-- | nvdが見出しで分ける変化の種類。
data SectionKind
  = VersionChanges
  | SelectionStateChanges
  | AddedPackages
  | RemovedPackages
  deriving stock (Bounded, Enum, Eq, Show)

-- | 一覧の1行。
data Package = Package
  { install :: InstallState
  , selection :: SelectionState
  , name :: Text
  , before :: NonEmpty Version
  -- ^ バージョンの変化以外の一覧では、表示する唯一のバージョンの並び。
  , after :: Maybe (NonEmpty Version)
  -- ^ バージョンの変化の一覧でだけある。
  }
  deriving stock (Eq, Show)

-- | クロージャの中でどう変わったか。
data InstallState
  = Added
  | Removed
  | Upgraded
  | Downgraded
  | Changed
  deriving stock (Bounded, Enum, Eq, Show)

-- | nvdが状態の1文字目に使う文字。
installStateCode :: InstallState -> Char
installStateCode = \case
  Added -> 'A'
  Removed -> 'R'
  Upgraded -> 'U'
  Downgraded -> 'D'
  Changed -> 'C'

-- | `environment.systemPackages`に選ばれているか。
data SelectionState
  = Selected
  | Unselected
  | NewlySelected
  | NewlyUnselected
  deriving stock (Bounded, Enum, Eq, Show)

-- | nvdが状態の2文字目に使う文字。
selectionStateCode :: SelectionState -> Char
selectionStateCode = \case
  Selected -> '*'
  Unselected -> '.'
  NewlySelected -> '+'
  NewlyUnselected -> '-'

-- | バージョンの表示1つ分。
data Version = Version
  { label :: Maybe Text
  -- ^ バージョンの文字列。storeパスの名前にバージョンが無い時は無い。
  , count :: Int
  -- ^ 同じバージョンがクロージャに何回あるか。
  }
  deriving stock (Eq, Show)

-- | クロージャの大きさの変化。
data ClosureSize = ClosureSize
  { before :: Int
  -- ^ 比較元のクロージャのパスの数。
  , after :: Int
  -- ^ 比較先のクロージャのパスの数。
  , added :: Int
  , removed :: Int
  , diskUsage :: Integer
  -- ^ ディスク使用量の差。バイト数。
  }
  deriving stock (Eq, Show)
