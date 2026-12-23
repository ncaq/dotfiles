-- | 古いキーのうち、どれを消すかを決める。
--
-- サービスは最新のキーしか持たないので、それより古いキーは正規の利用者がいないまま有効でいる。
-- 漏れても誰も困らず気づかれもしないので、期限切れを待たずに消す。
-- ただし1つ前のキーは残す。
-- キーを書き出してからサービスが再起動して読み直すまでの間は、
-- 動いているサービスがまだ1つ前のキーを使っているからである。
-- AWSのIAMで1ユーザのアクセスキーが2つまでなのも、同じローテーションのためである。
module GarageSetup.Retention
  ( KeySummary (..)
  , keepCount
  , staleKeys
  ) where

import Data.List qualified as L
import GarageSetup.AccessKey (AccessKeyId)
import GarageSetup.KeyName (KeyName)
import Himari

-- | `ListKeys`が返すキーのうち、使う部分。
data KeySummary = KeySummary
  { accessKeyId :: AccessKeyId
  , name :: KeyName
  , created :: Maybe UTCTime
  -- ^ 古いGarageで作られたキーには作成日時が無い。
  }
  deriving stock (Eq, Show)

instance FromJSON KeySummary where
  parseJSON = withObject "KeySummary" \o ->
    KeySummary <$> o .: "id" <*> o .: "name" <*> o .:? "created"

-- | 1つのサービスについて残すキーの数。今作ったキーも数に含む。
keepCount :: Int
keepCount = 2

-- | 消すキーを、名前と今作ったキーとキーの一覧から決める。
--
-- 名前が一致するキーを新しい順に並べて、今作ったキーと合わせて`keepCount`個を残し、残りを返す。
-- 今作ったキーは作成日時によらず必ず残す。
-- 時計のずれなどで古く見えても、サービスへ渡したキーを消してはいけないからである。
-- 作成日時の無いキーは最も古いものとして扱う。
staleKeys :: KeyName -> AccessKeyId -> [KeySummary] -> [AccessKeyId]
staleKeys name current keys =
  drop (keepCount - 1) ((.accessKeyId) <$> L.sortOn (Down . (.created)) others)
 where
  others = [key | key <- keys, key.name == name, key.accessKeyId /= current]
