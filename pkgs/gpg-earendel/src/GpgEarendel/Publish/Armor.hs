-- | 送り先へ送る公開鍵のファイルの読み取り。
module GpgEarendel.Publish.Armor
  ( readArmoredPublicKey
  ) where

import Data.ByteString qualified as B
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Publish.Error (PublishError (..))
import Himari

-- | ASCII armorの公開鍵のファイルを、文字列として読む。
--
-- 公開鍵のブロックで始まらないファイルと、秘密鍵のブロックを含むファイルは断る。
-- 宣言のファイルで公開鍵のファイルと秘密鍵を書き出したファイルを取り違えても、
-- gpgはどちらも1つの証明書として読めてしまうので、送る直前のここで止める。
-- 秘密鍵を扱う道具なので、外へ出すものは公開鍵だと確かめてから渡す。
readArmoredPublicKey :: (MonadIO m, MonadThrow m) => FilePath -> m Text
readArmoredPublicKey path = do
  armored <-
    liftIO (B.readFile path) >>= either (const (throwM (NotArmored path))) pure . TE.decodeUtf8'
  let headers = filter ("-----BEGIN PGP " `T.isPrefixOf`) (fmap T.strip (T.lines armored))
  unless (not (null headers) && all (== "-----BEGIN PGP PUBLIC KEY BLOCK-----") headers) do
    throwM (NotArmored path)
  pure armored
