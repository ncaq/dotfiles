-- | 宛先の引数の読み方と、リクエストに書く形のテスト。
module Spec.DestinationSpec (tests) where

import Himari
import MuseTunnelConnect.Destination (Destination (..), authority, destinationFrom)
import MuseTunnelConnect.Failure (ConfigFailure (..))
import Test.Sandwich
import Text.URI (mkHost)

tests :: TopSpec
tests = do
  describe "destinationFrom" do
    it "ホストとポートを読む" do
      host <- mkHost "ssh.forgejo.ncaq.net"
      destinationFrom ["ssh.forgejo.ncaq.net", "22"] >>= (`shouldBe` Destination{host, port = 22})
    for_ ["fd7a:115c:a1e0::1", "[fd7a:115c:a1e0::1]"] \address ->
      it ("IPv6のアドレスの" <> convert address <> "を、角括弧で囲んだ形で読む") do
        host <- mkHost "[fd7a:115c:a1e0::1]"
        destinationFrom [address, "65535"] >>= (`shouldBe` Destination{host, port = 65535})
    for_ [[], ["host"], ["host", "22", "extra"]] \arguments ->
      it ("引数が" <> show (length arguments) <> "つなら失敗にする") do
        destinationFrom arguments `shouldThrow` (== InvalidArguments arguments)
    for_
      [ ""
      , "host name"
      , "host\r\nX-Injected: 1"
      , "host/path"
      , "user@host"
      , "fd7a::1::2"
      , -- ASCII以外の空白や改行や制御文字も、modern-uriの版に関わらず弾く。
        "host\x85name"
      , "host\xa0name"
      , "host\x2028name"
      , "host\x202ename"
      ]
      \host ->
        it ("ホストが" <> show host <> "なら失敗にする") do
          destinationFrom [host, "22"] `shouldThrow` (== InvalidDestinationHost host)
    for_ ["", "0", "65536", "-1", "0x16", " 22", "22 ", "ssh"] \port ->
      it ("ポートが" <> show port <> "なら失敗にする") do
        destinationFrom ["host", port] `shouldThrow` (== InvalidDestinationPort port)
  describe "authority" do
    it "ホストとポートを`:`で繋ぐ" do
      destinationFrom ["ssh.forgejo.ncaq.net", "22"]
        >>= ((`shouldBe` "ssh.forgejo.ncaq.net:22") . authority)
    it "IPv6のアドレスは角括弧で囲む" do
      destinationFrom ["fd7a:115c:a1e0::1", "22"]
        >>= ((`shouldBe` "[fd7a:115c:a1e0::1]:22") . authority)
