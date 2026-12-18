-- | 環境に依らず決まっている設定。テストで差し替えられるように値として持つ。
module MuseTunnelConnect.Settings
  ( Settings (..)
  , defaultSettings
  ) where

import Himari
import Network.Socket (PortNumber)

data Settings = Settings
  { port :: PortNumber
  -- ^ プロキシに接続するポート。
  , connectTimeout :: Int
  -- ^ プロキシへの接続を待つ上限のマイクロ秒。アドレスごとに掛ける。
  , responseTimeout :: Int
  -- ^ CONNECTのリクエストを送ってから、応答のヘッダが終わるまでを待つ上限のマイクロ秒。
  --
  -- トンネルを開いた後の中継には掛けない。
  -- gitはサーバがパックを作っている間のように、長く何も流れないことがある。
  }
  deriving stock (Eq, Show)

-- | 実際に動かす時の設定。
--
-- ポートは、ランタイムのtailnet用のプロキシが待ち受けているものである。
-- `HTTPS_PROXY`が指す普通のプロキシと同じホストの、別のポートにある。
defaultSettings :: Settings
defaultSettings =
  Settings
    { port = 3130
    , connectTimeout = 10 * 1000000
    , responseTimeout = 30 * 1000000
    }
