-- | storeパスの名前を、パッケージ名とバージョンに分ける。
--
-- nvdの`NIX_STORE_PATH_REGEX`と同じ分け方をする。
-- 2文字目以降で最初に現れる、数字が後ろに続く`-`で分ける。
--
-- > foo-bar-1.2-lib  ->  foo-bar と 1.2-lib
-- > system-path      ->  system-path とバージョン無し
--
-- 出力の名前の`-lib`などはバージョンの側に付くので、
-- 同じパッケージの別の出力は、同じ名前の別のバージョンとして数えられる。
module NvdPrDiff.PackageName
  ( splitVersion
  ) where

import Data.Char (isDigit)
import Data.Text qualified as T
import Himari

-- | storeパスの名前を受け取って、パッケージ名と、あればバージョンを返す。
splitVersion :: Text -> (Text, Maybe Text)
splitVersion raw = case find versioned (T.breakOnAll "-" name) of
  Just (pname, rest) -> (pname, Just (T.drop 1 rest))
  Nothing -> (name, Nothing)
 where
  -- nvdはderivationも比べられるように`.drv`を取り除く。
  name = fromMaybe raw (mfilter (not . T.null) (T.stripSuffix ".drv" raw))
  versioned (pname, rest) =
    not (T.null pname) && maybe False (isDigit . fst) (T.uncons (T.drop 1 rest))
