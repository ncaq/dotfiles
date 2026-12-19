-- | パスフレーズ。
module GpgEarendel.Pinentry.Passphrase
  ( Passphrase
  , fromText
  , unPassphrase
  ) where

import Data.Text qualified as T
import Himari

-- | パスフレーズ。
--
-- ログや例外の文に出ないように、`Show`は中身を出さない。
-- pinentryはUTF-8で返すので、バイト列ではなく文字列として持つ。
-- 構築子は公開せず、`fromText`で作る。
newtype Passphrase = Passphrase Text
  deriving stock (Eq)

instance Show Passphrase where
  show _ = "<passphrase>"

-- | 文字列をパスフレーズにする。
--
-- gpgへは標準入力の1行として渡すので、改行のあるものは`Nothing`にする。
fromText :: Text -> Maybe Passphrase
fromText text
  | T.any (`elem` ['\r', '\n']) text = Nothing
  | otherwise = Just (Passphrase text)

unPassphrase :: Passphrase -> Text
unPassphrase (Passphrase text) = text
