-- | `HTTPS_PROXY`の読み方のテスト。
module Spec.ProxySpec (tests) where

import Data.List (isInfixOf)
import Fixture
import Himari
import MuseTunnelConnect.Failure (ConfigFailure (..))
import MuseTunnelConnect.Proxy (Credentials (..), ProxyServer (..), proxyFrom, resolvableName)
import Test.Sandwich
import Text.URI (mkHost)

-- | `HTTPS_PROXY`だけを持つ環境から読む。
fromUrl :: (MonadThrow m) => Text -> m ProxyServer
fromUrl url = proxyFrom (variables [("HTTPS_PROXY", url)])

-- | ホストと認証情報から、期待するプロキシを組み立てる。
expected :: (MonadThrow m) => Text -> Maybe ByteString -> m ProxyServer
expected name credentials = do
  host <- mkHost name
  pure ProxyServer{host, credentials = Credentials <$> credentials}

tests :: TopSpec
tests = do
  describe "proxyFrom" do
    it "ホストと認証情報を読み、ポートは読まない" do
      proxy <- expected "proxy.example" (Just "user:password")
      fromUrl "http://user:password@proxy.example:8080" >>= (`shouldBe` proxy)
    it "認証情報のパーセントエンコードを解く" do
      proxy <- expected "proxy.example" (Just (convert ("user:p@ss:wordあ" :: Text)))
      fromUrl "http://us%65r:p%40ss%3Aword%E3%81%82@proxy.example:8080" >>= (`shouldBe` proxy)
    it "パスワードが無ければ空として扱う" do
      proxy <- expected "proxy.example" (Just "user:")
      fromUrl "http://user@proxy.example:8080" >>= (`shouldBe` proxy)
    it "認証情報が無ければ、無いものとして読む" do
      proxy <- expected "proxy.example" Nothing
      fromUrl "http://proxy.example:8080" >>= (`shouldBe` proxy)
    it "IPv6のアドレスを読む" do
      proxy <- expected "[fd7a:115c:a1e0::1]" Nothing
      fromUrl "http://[fd7a:115c:a1e0::1]:8080" >>= (`shouldBe` proxy)
    it "認証情報を表示に出さない" do
      proxy <- fromUrl "http://user:password@proxy.example:8080"
      filter (`isInfixOf` show proxy) ["user", "password"] `shouldBe` []
      ("Credentials <redacted>" `isInfixOf` show proxy) `shouldBe` True
    for_ [[], [("HTTPS_PROXY", "")]] \environment ->
      it ("環境が" <> show environment <> "なら失敗にする") do
        proxyFrom (variables environment) `shouldThrow` (== MissingProxy)
    for_
      [ "proxy.example:8080"
      , "not a url"
      , "http://"
      , "file:///etc/passwd"
      , -- ユーザが空の認証情報は、URLとして読めないものとする。
        "http://:password@proxy.example:8080"
      ]
      \url ->
        it (convert url <> "は失敗にする") do
          fromUrl url `shouldThrow` (== InvalidProxyUrl)
    it "スキームの大文字と小文字は区別しない" do
      proxy <- expected "proxy.example" Nothing
      fromUrl "HTTP://proxy.example:8080" >>= (`shouldBe` proxy)
    -- 平文のTCPで認証情報を送るので、TLSで話すプロキシを指していたら送らずに止める。
    for_
      [ ("https://user:password@proxy.example:8080", Just "https")
      , ("//proxy.example", Nothing)
      ]
      \(url, scheme) ->
        it (convert url <> "はスキームがhttpではないので失敗にする") do
          fromUrl url `shouldThrow` (== UnsupportedProxyScheme scheme)
  describe "resolvableName" do
    it "ホスト名はそのまま返す" do
      mkHost "proxy.example" >>= ((`shouldBe` "proxy.example") . resolvableName)
    it "IPv6のアドレスは角括弧を外す" do
      mkHost "[fd7a:115c:a1e0::1]" >>= ((`shouldBe` "fd7a:115c:a1e0::1") . resolvableName)
