-- | Gitの参照名に埋め込む部分の検証。
module GitRepoSubscribe.RefNamePart
  ( isValidRefNamePart
  ) where

import Data.Text (isInfixOf, isPrefixOf, isSuffixOf, splitOn)
import Himari

-- | `/`で区切った参照名の一部として、`git-check-ref-format(1)`の規則を満たすか。
--
-- ブランチ名やリモート名のように、参照名の途中や末尾に埋め込む値を検証する。
-- 末尾の`.`のような参照名の全体にだけ掛かる規則は、埋め込む位置で変わるので使う側で足す。
isValidRefNamePart :: Text -> Bool
isValidRefNamePart value =
  not (any (`isInfixOf` value) ["..", "@{"])
    && not (any forbidden (convert value :: String))
    && all validComponent (splitOn "/" value)
 where
  -- 制御文字と空白と、Gitがリビジョンの記法やglobに使う記号。
  forbidden c = c < ' ' || c == '\DEL' || c `elem` (" ~^:?*[\\" :: String)
  -- 空の要素を弾くので、先頭と末尾の`/`と連続した`/`もここで落ちる。
  validComponent component =
    component /= mempty && not ("." `isPrefixOf` component) && not (".lock" `isSuffixOf` component)
