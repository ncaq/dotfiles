-- | 2つのクロージャの差分の求め方のテスト。
--
-- 期待する区分と状態は、nvdが同じクロージャの組をどう表示するかに合わせている。
-- トップレベルと`system-path`は、どのテストでも両方にあってバージョンが同じなので、一覧には出ない。
module Spec.DiffSpec (tests) where

import Data.List.NonEmpty (NonEmpty ((:|)))
import Fixture (closure, system)
import Himari
import NvdPrDiff.Diff
import NvdPrDiff.Report
import Test.Sandwich

single :: Text -> Version
single = occurring 1

-- | 同じバージョンが指定の回数だけ続いたもの。
occurring :: Int -> Text -> Version
occurring count raw = Version{label = Just raw, count}

-- | 比較元と比較先の、選ばれたパスと選ばれていないパスから差分を求める。
diffSystems :: (MonadThrow m) => ([Text], [Text]) -> ([Text], [Text]) -> m Report
diffSystems (oldSelected, oldOthers) (newSelected, newOthers) =
  diffClosures <$> system "y" oldSelected oldOthers <*> system "z" newSelected newOthers

-- | 区分ごとの、パッケージから取り出した値の並び。
perSection :: (Package -> a) -> Report -> [(SectionKind, [a])]
perSection extract report =
  fmap (\section -> (section.kind, fmap extract section.packages)) report.sections

tests :: TopSpec
tests = describe "diffClosures" do
  describe "バージョンの変化" do
    it "比較元の最大が比較先の最小より小さければ、上がったとする" do
      report <- diffSystems ([], ["a-foo-1.0", "b-foo-1.1"]) ([], ["c-foo-1.2", "d-foo-2.0"])
      report.sections
        `shouldBe` [ Section
                       { kind = VersionChanges
                       , packages =
                           [ Package
                               { install = Upgraded
                               , selection = Unselected
                               , name = "foo"
                               , before = single "1.0" :| [single "1.1"]
                               , after = Just (single "1.2" :| [single "2.0"])
                               }
                           ]
                       }
                   ]
    it "比較元の最小が比較先の最大より大きければ、下がったとする" do
      report <- diffSystems ([], ["a-foo-1.10"]) ([], ["b-foo-1.9"])
      perSection (.install) report `shouldBe` [(VersionChanges, [Downgraded])]
    it "範囲が重なる時は、変わったとだけする" do
      report <- diffSystems ([], ["a-foo-1.0", "b-foo-2.0"]) ([], ["c-foo-1.5"])
      perSection (.install) report `shouldBe` [(VersionChanges, [Changed])]
    it "同じバージョンが続く分は数にまとめ、出力の名前の付いたものは別のバージョンとして並べる" do
      report <-
        diffSystems
          ([], ["a-foo-1.0", "b-foo-1.0", "c-foo-1.0-lib"])
          ([], ["a-foo-1.0", "c-foo-1.0-lib", "d-foo-1.0-lib", "e-foo-1.0-lib"])
      report.sections
        `shouldBe` [ Section
                       { kind = VersionChanges
                       , packages =
                           [ Package
                               { install = Changed
                               , selection = Unselected
                               , name = "foo"
                               , before = occurring 2 "1.0" :| [single "1.0-lib"]
                               , after = Just (single "1.0" :| [occurring 3 "1.0-lib"])
                               }
                           ]
                       }
                   ]
    it "区切りの文字だけが違うバージョンは、同じバージョンとして変化に数えない" do
      report <- diffSystems ([], ["a-foo-1.0"]) ([], ["b-foo-1_0"])
      report.sections `shouldBe` []
  describe "選択状態" do
    it "バージョンが同じで選ばれなくなったものを、選択状態の変化にする" do
      report <- diffSystems (["a-foo-1.0"], []) ([], ["a-foo-1.0"])
      report.sections
        `shouldBe` [ Section
                       { kind = SelectionStateChanges
                       , packages =
                           [ Package
                               { install = Changed
                               , selection = NewlyUnselected
                               , name = "foo"
                               , before = pure (single "1.0")
                               , after = Nothing
                               }
                           ]
                       }
                   ]
    it "バージョンが変わったものは、選択状態が変わってもバージョンの変化にだけ出す" do
      report <- diffSystems ([], ["a-foo-1.0"]) (["b-foo-1.1"], [])
      perSection (.selection) report `shouldBe` [(VersionChanges, [NewlySelected])]
    it "両方で選ばれているものと、どちらでも選ばれていないものを区別する" do
      report <- diffSystems (["a-foo-1.0"], ["b-bar-1.0"]) (["c-foo-1.1"], ["d-bar-1.1"])
      perSection (\package -> (package.name, package.selection)) report
        `shouldBe` [(VersionChanges, [("bar", Unselected), ("foo", Selected)])]
    -- 選ばれているかはパッケージ名で見るので、選ばれた出力が1つでもあれば選ばれているとする。
    it "同じパッケージ名の別のパスが選ばれていれば、選ばれているとする" do
      report <- diffSystems (["a-foo-1.0"], ["b-foo-1.0-lib"]) (["c-foo-1.1"], ["d-foo-1.1-lib"])
      perSection (.selection) report `shouldBe` [(VersionChanges, [Selected])]
  describe "追加と削除" do
    it "片方にしか無いパッケージを、追加と削除に分ける" do
      report <- diffSystems ([], ["a-gone", "b-kept-1"]) (["c-new-0.1"], ["b-kept-1"])
      report.sections
        `shouldBe` [ Section
                       { kind = AddedPackages
                       , packages =
                           [ Package
                               { install = Added
                               , selection = NewlySelected
                               , name = "new"
                               , before = pure (single "0.1")
                               , after = Nothing
                               }
                           ]
                       }
                   , Section
                       { kind = RemovedPackages
                       , packages =
                           [ Package
                               { install = Removed
                               , selection = Unselected
                               , name = "gone"
                               , -- 名前にバージョンの無いstoreパス。
                                 before = pure Version{label = Nothing, count = 1}
                               , after = Nothing
                               }
                           ]
                       }
                   ]
  describe "並び" do
    it "区分はnvdの順に並べ、区分の中はパッケージ名の順に並べる" do
      report <-
        diffSystems
          (["a-moved-1"], ["b-zeta-1", "c-alpha-1", "d-gone-2", "e-gone-1"])
          ([], ["a-moved-1", "f-zeta-2", "g-alpha-2", "h-new-b-1", "i-new-a-1"])
      perSection (.name) report
        `shouldBe` [ (VersionChanges, ["alpha", "zeta"])
                   , (SelectionStateChanges, ["moved"])
                   , (AddedPackages, ["new-a", "new-b"])
                   , (RemovedPackages, ["gone"])
                   ]
  describe "クロージャの大きさ" do
    it "同じバージョンで中身だけが違うパスは一覧に出さず、増減の数にだけ数える" do
      report <-
        diffSystems ([], ["a-foo-1.0", "b-kept-1"]) ([], ["c-foo-1.0", "b-kept-1", "d-bar-1"])
      report
        `shouldBe` Report
          { sections =
              [ Section
                  { kind = AddedPackages
                  , packages =
                      [ Package
                          { install = Added
                          , selection = Unselected
                          , name = "bar"
                          , before = pure (single "1")
                          , after = Nothing
                          }
                      ]
                  }
              ]
          , -- トップレベルと`system-path`も中身が違うので、増減に数える。
            closure = ClosureSize{before = 4, after = 5, added = 4, removed = 3, diskUsage = 1}
          }
    it "ディスク使用量の差を、全てのパスの大きさの合計の差にする" do
      old <- closure "a-top-1" [("a-top-1", 100, ["b-foo-1.0"]), ("b-foo-1.0", 1000, [])]
      new <- closure "a-top-1" [("a-top-1", 100, [])]
      (diffClosures old new).closure
        `shouldBe` ClosureSize{before = 2, after = 1, added = 0, removed = 1, diskUsage = -1000}
