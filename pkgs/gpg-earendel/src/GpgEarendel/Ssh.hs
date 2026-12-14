-- | gpgの`--export-ssh-key`の出力を読む。
module GpgEarendel.Ssh
  ( SshError (..)
  , parseSshKey
  ) where

import Data.Char (isAlphaNum, isAscii)
import GpgEarendel.Parser
import Himari hiding (try)
import Text.Megaparsec hiding (many, some, try)
import Text.Megaparsec.Char

newtype SshError
  = -- | OpenSSHの公開鍵の1行として読めない。
    InvalidSshKey Bundle
  deriving stock (Eq, Show)

instance Exception SshError where
  displayException = \case
    InvalidSshKey bundle ->
      "gpgの出力をOpenSSHの公開鍵として読めません:\n" <> errorBundlePretty bundle

-- | `ssh-ed25519 AAAA... openpgp:0x6A6E5D0A`のような、OpenSSHの公開鍵の1行を読む。
--
-- 鍵の種類、Base64の鍵、コメントを空白で区切った1行が、改行で終わる。
-- `authorized_keys`にそのまま書けるように、末尾の改行を除いた行を返す。
parseSshKey :: (MonadThrow m) => Text -> m Text
parseSshKey = parseText InvalidSshKey (fst <$> match line <* eol)
 where
  line = keyType *> char ' ' *> base64 *> optional (char ' ' *> comment)
  keyType = takeWhile1P (Just "鍵の種類") (asciiAlphaNumOr ['-', '@', '.'])
  base64 = takeWhile1P (Just "Base64") (asciiAlphaNumOr ['+', '/', '='])
  asciiAlphaNumOr symbols c = isAscii c && (isAlphaNum c || c `elem` symbols)
  comment = takeWhile1P (Just "コメント") (`notElem` ['\n', '\r'])
