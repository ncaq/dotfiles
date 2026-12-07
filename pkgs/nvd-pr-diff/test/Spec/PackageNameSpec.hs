-- | storeパスの名前を、パッケージ名とバージョンに分けるテスト。
--
-- 期待する値は、nvdの`NIX_STORE_PATH_REGEX`が同じ名前をどう分けるかに合わせている。
module Spec.PackageNameSpec (tests) where

import Himari
import NvdPrDiff.PackageName
import Test.Sandwich

tests :: TopSpec
tests = describe "splitVersion" do
  for_
    [ ("pcre2-10.49", ("pcre2", Just "10.49"))
    , -- 名前の中の`-`では分けない。
      ("util-linux-minimal-2.42.4", ("util-linux-minimal", Just "2.42.4"))
    , -- 出力の名前はバージョンの側に付く。
      ("util-linux-2.42.4-bin", ("util-linux", Just "2.42.4-bin"))
    , -- 数字が続く最初の`-`で分ける。
      ("glibc-2.44-57", ("glibc", Just "2.44-57"))
    , ("kitty-themes-0-unstable-2026-03-31", ("kitty-themes", Just "0-unstable-2026-03-31"))
    , -- 数字で始まる名前は、先頭では分けない。
      ("7zip-24.09", ("7zip", Just "24.09"))
    , -- `-`が続く時は、数字の直前のものだけが区切りになる。
      ("a--1", ("a-", Just "1"))
    , -- 数字が続かない`-`しか無ければバージョンは無い。
      ("system-path", ("system-path", Nothing))
    , ("hm_kittykitty.conf", ("hm_kittykitty.conf", Nothing))
    , ("-1foo", ("-1foo", Nothing))
    , -- derivationは`.drv`を除いてから分ける。
      ("pcre2-10.49.drv", ("pcre2", Just "10.49"))
    , ("system-path.drv", ("system-path", Nothing))
    , (".drv", (".drv", Nothing))
    ]
    \(name, expected) ->
      it (convert name <> "を分ける") do
        splitVersion name `shouldBe` expected
