-- | バケットのグローバルエイリアス。
--
-- 利用するサービスの名前をそのまま使う。
-- キーの名前(`GarageSetup.KeyName`)と、キーファイルを渡すユーザとグループの名前も、この名前から決まる。
module GarageSetup.BucketName
  ( BucketName (..)
  ) where

import Himari

newtype BucketName = BucketName Text
  deriving stock (Eq, Show)
  deriving newtype (IsString, ToJSON)
