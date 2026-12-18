-- | CONNECTの応答の読み方のテスト。
module Spec.ResponseSpec (tests) where

import Data.ByteString qualified as B
import Himari
import MuseTunnelConnect.Failure (TunnelFailure (..))
import MuseTunnelConnect.Response (Progress (..), maxHeadLength, progress)
import Test.Sandwich

tests :: TopSpec
tests = describe "progress" do
  for_ ["", "HTTP/1.1 200 OK", "HTTP/1.1 200 OK\r\nVia: proxy\r\n"] \received ->
    it (show received <> "はまだ終わっていないものとする") do
      progress received >>= (`shouldBe` Incomplete)
  it "200ならトンネルが開いたものとする" do
    progress "HTTP/1.1 200 Connection established\r\n\r\n" >>= (`shouldBe` Established "")
  it "ヘッダの後ろに続くバイト列を、宛先からのものとして返す" do
    progress "HTTP/1.0 200 OK\r\nVia: proxy\r\n\r\nSSH-2.0-\r\n\r\n"
      >>= (`shouldBe` Established "SSH-2.0-\r\n\r\n")
  it "理由の句が無くても読む" do
    progress "HTTP/1.1 204\r\n\r\n" >>= (`shouldBe` Established "")
  it "2xx以外は、状態コードと理由の句を持つ失敗にする" do
    progress "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic\r\n\r\n"
      `shouldThrow` (== Rejected 407 "Proxy Authentication Required")
  -- 状態行のどこかに` 200 `があるだけでは成功にしない。
  it "理由の句に200とあっても、状態コードで判断する" do
    progress "HTTP/1.1 502 upstream said 200 OK\r\n\r\n"
      `shouldThrow` (== Rejected 502 "upstream said 200 OK")
  for_ ["SSH-2.0-OpenSSH\r\n\r\n", "HTTP/2 200\r\n\r\n", "HTTP/1.1 OK\r\n\r\n"] \received ->
    it (show received <> "は読めない応答として失敗にする") do
      progress received `shouldThrow` \case
        MalformedResponse _ -> True
        _ -> False
  it "上限の長さを超えてもヘッダが終わらなければ失敗にする" do
    progress (B.replicate (maxHeadLength + 1) 0x61) `shouldThrow` (== OversizedResponse)
