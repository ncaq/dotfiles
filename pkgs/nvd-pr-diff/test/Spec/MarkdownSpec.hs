-- | コメントの本文の組み立てのテスト。
module Spec.MarkdownSpec (tests) where

import Data.List.NonEmpty (NonEmpty ((:|)))
import Data.Text (intercalate)
import Himari
import NvdPrDiff.Markdown
import NvdPrDiff.Report
import Test.Sandwich

closure :: ClosureSize
closure = ClosureSize{before = 1234, after = 1240, added = 10, removed = 4, diskUsage = 1258291}

-- | `closure`をnvdの形で書いたもの。
closureLine :: Text
closureLine =
  "Closure size: 1234 -> 1240 (10 paths added, 4 paths removed, delta +6, disk usage +1.2MiB)."

report :: [Section] -> Report
report sections = Report{sections, closure}

single :: Text -> Version
single raw = Version{label = Just raw, count = 1}

upgraded :: Package
upgraded =
  Package
    { install = Upgraded
    , selection = Unselected
    , name = "foo"
    , before = pure (single "1.0")
    , after = Just (single "1.1" :| [Version{label = Just "1.2", count = 2}])
    }

system :: Package
system =
  Package
    { install = Changed
    , selection = Unselected
    , name = "nixos-system-seminar"
    , before = pure (single "26.05.1")
    , after = Just (pure (single "26.05.2"))
    }

tests :: TopSpec
tests = describe "render" do
  it "目印と見出しと表とクロージャの行を並べる" do
    render
      "seminar"
      "master"
      ( report
          [ Section{kind = VersionChanges, packages = [upgraded]}
          , -- Bash版が拾えていなかった区分。見出しも同じ形で出ることを固定する。
            Section
              { kind = SelectionStateChanges
              , packages =
                  [ Package
                      { install = Changed
                      , selection = NewlySelected
                      , name = "qux"
                      , before = pure (single "3.0")
                      , after = Nothing
                      }
                  ]
              }
          , Section
              { kind = RemovedPackages
              , packages =
                  [ Package
                      { install = Removed
                      , selection = NewlyUnselected
                      , name = "old-pkg"
                      , before = pure Version{label = Nothing, count = 2}
                      , after = Nothing
                      }
                  ]
              }
          ]
      )
      `shouldBe` intercalate
        "\n"
        [ marker
        , "## nvd diff: seminar (base: master)"
        , ""
        , "### Version changes"
        , ""
        , "| State | Package | Version |"
        , "| --- | --- | --- |"
        , "| `U.` | `foo` | `1.0` -> `1.1, 1.2 x2` |"
        , ""
        , "### Selection state changes"
        , ""
        , "| State | Package | Version |"
        , "| --- | --- | --- |"
        , "| `C+` | `qux` | `3.0` |"
        , ""
        , "### Removed packages"
        , ""
        , "| State | Package | Version |"
        , "| --- | --- | --- |"
        , "| `R-` | `old-pkg` | `<none> x2` |"
        , ""
        , closureLine
        , ""
        ]
  it "nixos-systemは載せず、空になった区分は見出しごと省く" do
    render
      "seminar"
      "master"
      ( report
          [ Section{kind = VersionChanges, packages = [system]}
          , Section
              { kind = AddedPackages
              , packages = [upgraded{install = Added, selection = Selected, after = Nothing}]
              }
          ]
      )
      `shouldBe` intercalate
        "\n"
        [ marker
        , "## nvd diff: seminar (base: master)"
        , ""
        , "### Added packages"
        , ""
        , "| State | Package | Version |"
        , "| --- | --- | --- |"
        , "| `A*` | `foo` | `1.0` |"
        , ""
        , closureLine
        , ""
        ]
  it "何も残らなければ変化が無いと書く" do
    render "seminar" "master" (report [Section{kind = VersionChanges, packages = [system]}])
      `shouldBe` intercalate
        "\n"
        [ marker
        , "## nvd diff: seminar (base: master)"
        , ""
        , "No version or selection state changes."
        , ""
        , closureLine
        , ""
        ]
  it "減った差は負の数で書く" do
    render
      "seminar"
      "master"
      (report [])
        { closure = ClosureSize{before = 10, after = 8, added = 1, removed = 3, diskUsage = -512}
        }
      `shouldBe` intercalate
        "\n"
        [ marker
        , "## nvd diff: seminar (base: master)"
        , ""
        , "No version or selection state changes."
        , ""
        , "Closure size: 10 -> 8 (1 paths added, 3 paths removed, delta -2, disk usage -512B)."
        , ""
        ]
