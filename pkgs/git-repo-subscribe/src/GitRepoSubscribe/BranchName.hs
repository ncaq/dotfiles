-- | Gitから読んだブランチ名。
module GitRepoSubscribe.BranchName
  ( BranchName
  , parseBranchName
  , branchNameText
  ) where

import Data.Text (isPrefixOf, isSuffixOf)
import GitRepoSubscribe.Failure (BranchNameError (..))
import GitRepoSubscribe.RefNamePart (isValidRefNamePart)
import Himari

-- | Gitの参照名の規則を満たす、`refs/heads/`を除いたローカルブランチ名。
--
-- 構築子は公開せず、検証を通った値しか作れないようにする。
-- 不正な値を後続の`git fetch`のrefspecへ埋め込まないためである。
newtype BranchName = BranchName Text
  deriving stock (Eq, Show)

-- | `refs/heads/`を除いたブランチ名。
branchNameText :: BranchName -> Text
branchNameText (BranchName value) = value

-- | ブランチ名を`git check-ref-format --branch`と同じ規則で検証する。
--
-- 規則は`git-check-ref-format(1)`に列挙されているものである。
-- 検証を純粋関数にしておくために、Gitを呼ばずにここで判定する。
parseBranchName :: Text -> Either BranchNameError BranchName
parseBranchName value
  | valid = Right (BranchName value)
  | otherwise = Left (BranchNameError value)
 where
  valid =
    -- `HEAD`は参照名としては正しいが、ブランチ名としてはGitが拒否する。
    -- 逆に`@`だけの名前は、ブランチ名としてはGitが受け付ける。
    value /= "HEAD"
      && not ("-" `isPrefixOf` value)
      -- `refs/heads/`の後ろの末尾に置くので、参照名の全体の末尾の`.`もここで弾く。
      && not ("." `isSuffixOf` value)
      && isValidRefNamePart value
