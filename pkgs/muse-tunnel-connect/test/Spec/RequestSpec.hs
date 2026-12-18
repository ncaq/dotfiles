-- | CONNECTのリクエストの組み立てのテスト。
module Spec.RequestSpec (tests) where

import Himari
import MuseTunnelConnect.Destination (destinationFrom)
import MuseTunnelConnect.Proxy (Credentials (..))
import MuseTunnelConnect.Request (connectRequest)
import Test.Sandwich

tests :: TopSpec
tests = describe "connectRequest" do
  it "認証情報が無ければ、リクエストの行とHostだけを書く" do
    destination <- destinationFrom ["ssh.forgejo.ncaq.net", "22"]
    connectRequest destination Nothing
      `shouldBe` mconcat
        [ "CONNECT ssh.forgejo.ncaq.net:22 HTTP/1.1\r\n"
        , "Host: ssh.forgejo.ncaq.net:22\r\n"
        , "\r\n"
        ]
  it "認証情報があれば、Basic認証のヘッダを付ける" do
    destination <- destinationFrom ["fd7a:115c:a1e0::1", "2222"]
    connectRequest destination (Just (Credentials "user:password"))
      `shouldBe` mconcat
        [ "CONNECT [fd7a:115c:a1e0::1]:2222 HTTP/1.1\r\n"
        , "Host: [fd7a:115c:a1e0::1]:2222\r\n"
        , "Proxy-Authorization: Basic dXNlcjpwYXNzd29yZA==\r\n"
        , "\r\n"
        ]
