-- | 複数のアドレスへ順に接続を試す部分のテスト。
--
-- 接続が返らないアドレスは用意できないので、上限の時間で次へ進むことは確かめていない。
module Spec.TunnelSpec (tests) where

import Data.List.NonEmpty (NonEmpty ((:|)))
import Fixture
import Himari
import MuseTunnelConnect.Failure (TunnelFailure (..))
import MuseTunnelConnect.Tunnel (connectFirst)
import Network.Socket (SockAddr (SockAddrInet6), close, getPeerName)
import Test.Sandwich

-- | アドレスごとの接続の上限のマイクロ秒。
limit :: Int
limit = 5000000

tests :: TopSpec
tests = describe "connectFirst" do
  it "拒否されるアドレスを飛ばして、次のアドレスに繋がる" do
    withClosedPort \refusingPort -> withProxy (const (pure ())) \open -> do
      refusing <- loopbackAddress refusingPort
      accepting <- loopbackAddress open
      peer <-
        bracket
          (connectFirst limit (refusing :| [refusing, accepting]))
          (liftIO . close)
          (liftIO . getPeerName)
      case peer of
        SockAddrInet6 port _ _ _ -> port `shouldBe` open
        other -> expectationFailure ("IPv6ではないアドレスに繋がりました: " <> show other)
  it "全てのアドレスに拒否されたら、接続の失敗にする" do
    withClosedPort \refusingPort -> do
      refusing <- loopbackAddress refusingPort
      connectFirst limit (refusing :| [refusing]) `shouldThrow` \case
        Unreachable _ -> True
        _ -> False
