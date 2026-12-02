-- | リモートの名前の検証のテスト。
module Spec.RemoteNameSpec (tests) where

import Fixture (gitSucceedsOutside)
import GitRepoSubscribe.Failure (RemoteNameError (..))
import GitRepoSubscribe.RemoteName
import Himari
import Test.Sandwich

-- | 受け付けるべきリモートの名前。
accepted :: [Text]
accepted =
  [ "origin"
  , "upstream"
  , "nested/remote"
  , "日本語"
  , -- ブランチ名と違って、参照名の途中に置くので以下もGitは受け付ける。
    "-option"
  , "HEAD"
  , "@"
  , "trailing."
  ]

-- | 拒否すべきリモートの名前。
--
-- ブランチの追跡先に書ける、名前ではない値も含める。
rejected :: [Text]
rejected =
  [ ""
  , "."
  , ".."
  , "https://example.com/repo.git"
  , "git@example.com:repo.git"
  , "/absolute/repo"
  , "../relative/repo"
  , ".hidden"
  , "remote.lock"
  , "trailing/"
  , "double//slash"
  , "invalid..remote"
  , "with space"
  , "with~tilde"
  , "with^caret"
  , "with?question"
  , "with*star"
  , "with[bracket"
  , "with\\backslash"
  , "with@{brace"
  , "with\ttab"
  , "with\DELdelete"
  ]

tests :: TopSpec
tests = describe "parseRemoteName" do
  for_ accepted \name ->
    it (show name <> "を受け付ける") do
      (remoteNameText <$> parseRemoteName name) `shouldBe` Right name
  for_ rejected \name ->
    it (show name <> "を拒否する") do
      parseRemoteName name `shouldBe` Left (RemoteNameError name)
  -- `git remote add`は、名前の下に追跡refを置くrefspecが正しいかで検証する。
  -- 規則を自前で書いているので、その参照名へのGit本体の判定とずれていないことを確かめる。
  describe "git check-ref-formatのrefs/remotes/<name>/testへの判定と一致する" do
    for_ (accepted <> rejected) \name ->
      it (show name) do
        byGit <- gitSucceedsOutside ["check-ref-format", "refs/remotes/" <> convert name <> "/test"]
        isRight (parseRemoteName name) `shouldBe` byGit
