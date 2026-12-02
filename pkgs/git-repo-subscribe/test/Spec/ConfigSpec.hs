-- | 設定ファイルの読み取りと検証のテスト。
module Spec.ConfigSpec (tests) where

import Data.Map.Strict qualified as Map
import GitRepoSubscribe.Config
import GitRepoSubscribe.Failure (ConfigError (..))
import GitRepoSubscribe.PartialCloneFilter (parsePartialCloneFilter)
import GitRepoSubscribe.RemoteUrl (parseRemoteUrl)
import GitRepoSubscribe.Repository (Repository (..))
import GitRepoSubscribe.WorktreePath (parseWorktreePath)
import Himari
import Test.Sandwich

-- | ヒアドキュメントで書いたJSONを設定として読む。
decodeConfig :: (MonadThrow m) => String -> m Config
decodeConfig = parseConfig . convert

-- | 検証を通した購読。
--
-- テスト用の値なので、検証に落ちたら例外にする。
repositoryOf :: (MonadThrow m) => Text -> FilePath -> Text -> m Repository
repositoryOf url path partialCloneFilter =
  either throwM pure $
    Repository
      <$> over _Left toException (parseRemoteUrl url)
      <*> over _Left toException (parseWorktreePath path)
      <*> over _Left toException (parsePartialCloneFilter partialCloneFilter)

tests :: TopSpec
tests = describe "parseConfig" do
  it "名前ごとの購読を読む" do
    nixpkgs <-
      repositoryOf "https://github.com/NixOS/nixpkgs.git" "/home/user/Desktop/nixpkgs" "blob:none"
    localRepository <-
      repositoryOf "file:///srv/repository.git" "/home/user/repository" "tree:0"
    decodeConfig
      [here|
        {
          "repositories": {
            "nixpkgs": {
              "url": "https://github.com/NixOS/nixpkgs.git",
              "path": "/home/user/Desktop/nixpkgs",
              "partialCloneFilter": "blob:none"
            },
            "local": {
              "url": "file:///srv/repository.git",
              "path": "/home/user/repository",
              "partialCloneFilter": "tree:0"
            }
          }
        }
      |]
      >>= (`shouldBe` Config (Map.fromList [("nixpkgs", nixpkgs), ("local", localRepository)]))
  it "購読が無い設定を受け付ける" do
    decodeConfig [here|{"repositories": {}}|] >>= (`shouldBe` Config mempty)
  it "検証に落ちた値は、その場所と理由を報告する" do
    try
      ( decodeConfig
          [here|
            {
              "repositories": {
                "bad": {
                  "url": "git://example.com/repository.git",
                  "path": "/home/user/repository",
                  "partialCloneFilter": "blob:none"
                }
              }
            }
          |]
      )
      >>= ( `shouldBe`
              Left
                ( InvalidConfig
                    ( "Error in $.repositories.bad.url: "
                        <> "unsupported Git remote URL scheme `git`; expected https, ssh, or file"
                    )
                )
          )
  it "同じ置き場所を綴りが違っても重なりとして拒否する" do
    try
      ( decodeConfig
          [here|
            {
              "repositories": {
                "one": {
                  "url": "https://example.com/one.git",
                  "path": "/home/user/repository",
                  "partialCloneFilter": "blob:none"
                },
                "two": {
                  "url": "https://example.com/two.git",
                  "path": "/home/user//./repository/",
                  "partialCloneFilter": "blob:none"
                }
              }
            }
          |]
      )
      >>= (`shouldBe` Left (OverlappingWorktrees "one" "two"))
  it "入れ子の置き場所を重なりとして拒否する" do
    try
      ( decodeConfig
          [here|
            {
              "repositories": {
                "outer": {
                  "url": "https://example.com/outer.git",
                  "path": "/home/user/repository",
                  "partialCloneFilter": "blob:none"
                },
                "inner": {
                  "url": "https://example.com/inner.git",
                  "path": "/home/user/repository/inner",
                  "partialCloneFilter": "blob:none"
                }
              }
            }
          |]
      )
      >>= (`shouldBe` Left (OverlappingWorktrees "inner" "outer"))
  it "名前の先頭が同じだけの隣の置き場所は受け付ける" do
    repository <-
      repositoryOf "https://example.com/repository.git" "/home/user/repository" "blob:none"
    repository2 <-
      repositoryOf "https://example.com/repository2.git" "/home/user/repository2" "blob:none"
    decodeConfig
      [here|
        {
          "repositories": {
            "repository": {
              "url": "https://example.com/repository.git",
              "path": "/home/user/repository",
              "partialCloneFilter": "blob:none"
            },
            "repository2": {
              "url": "https://example.com/repository2.git",
              "path": "/home/user/repository2",
              "partialCloneFilter": "blob:none"
            }
          }
        }
      |]
      >>= ( `shouldBe`
              Config (Map.fromList [("repository", repository), ("repository2", repository2)])
          )
