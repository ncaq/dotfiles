-- | Garageのキーの名前。
--
-- garage-setupが作ったキーだと見分けられるように、バケットの名前へ接頭辞を付ける。
-- 古いキーを消す時はこの名前が一致するキーだけを対象にして、
-- 手で作った同じ名前のキーを巻き込まないようにする。
module GarageSetup.KeyName
  ( KeyName (..)
  , keyNameOf
  ) where

import GarageSetup.BucketName (BucketName (..))
import Himari

newtype KeyName = KeyName Text
  deriving stock (Eq, Show)
  deriving newtype (FromJSON, IsString, ToJSON)

-- | バケットを使うサービスへ渡すキーの名前。
keyNameOf :: BucketName -> KeyName
keyNameOf (BucketName name) = KeyName ("garage-setup/" <> name)
