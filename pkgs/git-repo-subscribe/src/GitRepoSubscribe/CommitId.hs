-- | Gitから読んだコミットのID。
module GitRepoSubscribe.CommitId
  ( CommitId
  , parseCommitId
  ) where

import Data.Char (isHexDigit, toLower)
import GitRepoSubscribe.Failure (CommitIdError (..))
import Himari

-- | SHA-1かSHA-256の、省略されていないGitのオブジェクトID。
--
-- 16進の大文字と小文字の違いで別物にならないように小文字で持つ。
newtype CommitId = CommitId Text
  deriving stock (Eq, Show)

parseCommitId :: Text -> Either CommitIdError CommitId
parseCommitId value
  | length digits `elem` [40, 64] && all isHexDigit digits =
      Right (CommitId (convert (toLower <$> digits)))
  | otherwise = Left (CommitIdError value)
 where
  digits = convert value :: String
