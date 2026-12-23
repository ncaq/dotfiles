-- | gpgの出力の日時。
module GpgEarendel.Time
  ( Time (..)
  , fromUnix
  , expiryTimeSpec
  ) where

import Himari

-- | Nixから比べやすいようにUNIX時間の秒のまま持ち、
-- 検索して読めるようにISO 8601の文字列も添える。
data Time = Time
  { unix :: Integer
  , iso :: Text
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Time

fromUnix :: Integer -> Time
fromUnix seconds =
  Time
    { unix = seconds
    , iso = convert (iso8601Show (posixSecondsToUTCTime (fromInteger seconds)))
    }

-- | OpenSSHの`authorized_keys`の`expiry-time`に書く形。
--
-- `20310104070923Z`のように秒まで書き、末尾の`Z`でUTCとして読ませる。
-- `Z`が無いとsshdはシステムのタイムゾーンで読むので、ホストによって期限がずれる。
expiryTimeSpec :: Time -> Text
expiryTimeSpec time =
  convert
    (formatTime defaultTimeLocale "%Y%m%d%H%M%SZ" (posixSecondsToUTCTime (fromInteger time.unix)))
