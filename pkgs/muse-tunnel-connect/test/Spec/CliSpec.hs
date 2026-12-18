-- | 設定の読み取りから中継までの通しと、終了の仕方のテスト。
--
-- 偽のプロキシをループバックに立てて、パイプを標準入力と標準出力の代わりに繋ぐ。
module Spec.CliSpec (tests) where

import Data.ByteString qualified as B
import Data.Text (isInfixOf, isPrefixOf)
import Fixture
import Himari
import MuseTunnelConnect.Cli (runWith)
import MuseTunnelConnect.Settings (Settings (..), defaultSettings)
import MuseTunnelConnect.Tunnel (Streams (..))
import Network.Socket (PortNumber, SocketOption (Linger), StructLinger (..), setSockOpt)
import Network.Socket.ByteString (sendAll)
import System.Process qualified as Process
import Test.Sandwich

-- | ログを端末へ出さずに集めて、結果と共に返す。
--
-- `ExitCode`の例外で終わった時も、それまでのログを見られるように結果は`Either`で返す。
runCapturing :: (MonadIO m) => Himari SimpleEnv a -> m (Either ExitCode a, [Text])
runCapturing action = do
  logs <- newIORef []
  result <-
    runSimpleEnvWith
      (\_ _ _ message -> modifyIORef' logs (<> [convert (fromLogStr message)]))
      (try action)
  (result,) <$> readIORef logs

-- | 標準入力と標準出力の代わりにするパイプ。
data Pipes = Pipes
  { streams :: Streams
  -- ^ コマンドに渡す側。
  , toInput :: Handle
  -- ^ コマンドの入力へ書く。
  , fromOutput :: Handle
  -- ^ コマンドの出力を読む。
  }

-- | パイプを用意して、終わったら全ての端を閉じる。
withPipes :: (MonadUnliftIO m) => (Pipes -> m a) -> m a
withPipes action =
  -- himariが再exportしているtyped-processの`createPipe`は別物なので、修飾して呼ぶ。
  bracket (liftIO Process.createPipe) closeBoth \(input, toInput) ->
    bracket (liftIO Process.createPipe) closeBoth \(fromOutput, output) ->
      action Pipes{streams = Streams{input, output}, toInput, fromOutput}
 where
  closeBoth (reading, writing) = hClose reading *> hClose writing

-- | 揃っている設定で、偽のプロキシのポートに対して実行する。
runTo :: (MonadIO m) => PortNumber -> Pipes -> m (Either ExitCode (), [Text])
runTo port = runWithin Settings{port, connectTimeout = 5000000, responseTimeout = 5000000}

-- | 上限の時間も指定して、揃っている環境変数と引数で実行する。
runWithin :: (MonadIO m) => Settings -> Pipes -> m (Either ExitCode (), [Text])
runWithin settings pipes =
  runCapturing
    ( runWith
        settings
        pipes.streams
        (variables [("HTTPS_PROXY", proxyUrl)])
        ["forgejo.example", "22"]
    )

-- | 止まったままにならないように、10秒で打ち切って失敗にする。
finishing :: (MonadFail m, MonadUnliftIO m) => m a -> m a
finishing action = timeout 10000000 action >>= maybe (fail "10秒待っても終わりませんでした") pure

tests :: TopSpec
tests = describe "runWith" do
  it "CONNECTを送ってトンネルを開き、両方向に中継して、入力が終わったら成功で終わる" do
    request <- newEmptyMVar
    let serve connection = do
          receiveHead connection >>= putMVar request
          -- 応答のヘッダと同じ送信に、宛先からの最初のバイト列を続ける。
          sendAll connection "HTTP/1.1 200 Connection established\r\n\r\nSSH-2.0-"
          echo connection
    finishing . withPipes $ \pipes -> withProxy serve \port ->
      withAsync (runTo port pipes) \running -> do
        liftIO (B.hPut pipes.toInput "ping" *> hFlush pipes.toInput)
        liftIO (B.hGet pipes.fromOutput 12) >>= (`shouldBe` "SSH-2.0-ping")
        hClose pipes.toInput
        wait running >>= (`shouldBe` (Right (), []))
        readMVar request
          >>= ( `shouldBe`
                  mconcat
                    [ "CONNECT forgejo.example:22 HTTP/1.1\r\n"
                    , "Host: forgejo.example:22\r\n"
                    , "Proxy-Authorization: Basic dXNlcjpwQHNz\r\n"
                    , "\r\n"
                    ]
              )
  it "入力が終わっていなくても、宛先の側が閉じたら成功で終わる" do
    let serve connection = do
          void (receiveHead connection)
          sendAll connection "HTTP/1.1 200 OK\r\n\r\nbye"
    finishing . withPipes $ \pipes -> withProxy serve \port -> do
      runTo port pipes >>= (`shouldBe` (Right (), []))
      liftIO (B.hGet pipes.fromOutput 3) >>= (`shouldBe` "bye")
  it "プロキシが拒否したら理由を出して1で終わり、認証情報は出さない" do
    let serve connection = do
          void (receiveHead connection)
          sendAll connection "HTTP/1.1 407 Proxy Authentication Required\r\n\r\n"
    finishing . withPipes $ \pipes -> withProxy serve \port -> do
      (result, logs) <- runTo port pipes
      result `shouldBe` Left (ExitFailure 1)
      logs `shouldBe` ["プロキシがCONNECTを拒否しました: 407 Proxy Authentication Required"]
      filter (\line -> any (`isInfixOf` line) ["user", "p@ss", "p%40ss"]) logs `shouldBe` []
  it "プロキシが応答せずに閉じたら理由を出して1で終わる" do
    finishing . withPipes $ \pipes -> withProxy (void . receiveHead) \port -> do
      (result, logs) <- runTo port pipes
      result `shouldBe` Left (ExitFailure 1)
      logs `shouldBe` ["プロキシがCONNECTに応答せずに接続を閉じました"]
  it "プロキシに接続できなければ理由を出して1で終わる" do
    finishing . withPipes $ \pipes -> withClosedPort \port -> do
      (result, logs) <- runTo port pipes
      result `shouldBe` Left (ExitFailure 1)
      -- 理由の後ろにはOSの表示が続くので、前置きだけを比べる。
      (isPrefixOf "プロキシに接続できませんでした: " <$> logs) `shouldBe` [True]
  it "プロキシのホストを引けなければ、接続の失敗とは別の理由を出して1で終わる" do
    finishing . withPipes $ \pipes -> do
      (result, logs) <-
        runCapturing
          ( runWith
              defaultSettings
              pipes.streams
              -- `.invalid`は、解決できないことが決まっているトップレベルドメインである。
              (variables [("HTTPS_PROXY", "http://proxy.invalid:8080")])
              ["forgejo.example", "22"]
          )
      result `shouldBe` Left (ExitFailure 1)
      (isPrefixOf "プロキシのアドレスを引けませんでした: " <$> logs) `shouldBe` [True]
  it "接続した後にプロキシが切ったら、接続の失敗とは別の理由を出して1で終わる" do
    let serve connection = do
          void (receiveHead connection)
          -- 送り残しを待たずに閉じる設定にすると、閉じた時に相手へRSTが送られる。
          setSockOpt connection Linger StructLinger{sl_onoff = 1, sl_linger = 0}
    finishing . withPipes $ \pipes -> withProxy serve \port -> do
      (result, logs) <- runTo port pipes
      result `shouldBe` Left (ExitFailure 1)
      (isPrefixOf "プロキシとのCONNECTのやり取りに失敗しました: " <$> logs) `shouldBe` [True]
  it "プロキシが応答を返さなければ、上限の時間で理由を出して1で終わる" do
    -- リクエストを受け取ったまま、テストが終わるまで何も返さない。
    let serve connection = receiveHead connection *> threadDelay 10000000
    finishing . withPipes $ \pipes -> withProxy serve \port -> do
      (result, logs) <-
        runWithin Settings{port, connectTimeout = 5000000, responseTimeout = 200000} pipes
      result `shouldBe` Left (ExitFailure 1)
      logs `shouldBe` ["プロキシのCONNECTの応答を待ち切れませんでした"]
  it "トンネルを開いた後は、上限の時間より長く何も流れなくても中継を切らない" do
    let serve connection = do
          void (receiveHead connection)
          sendAll connection "HTTP/1.1 200 OK\r\n\r\n"
          -- 応答の上限の0.2秒より長く黙ってから送る。
          threadDelay 1000000
          sendAll connection "late"
    finishing . withPipes $ \pipes -> withProxy serve \port -> do
      runWithin Settings{port, connectTimeout = 5000000, responseTimeout = 200000} pipes
        >>= (`shouldBe` (Right (), []))
      liftIO (B.hGet pipes.fromOutput 4) >>= (`shouldBe` "late")
  it "HTTPS_PROXYが無ければ理由を出して1で終わる" do
    finishing . withPipes $ \pipes -> do
      (result, logs) <-
        runCapturing
          (runWith defaultSettings pipes.streams (variables []) ["forgejo.example", "22"])
      result `shouldBe` Left (ExitFailure 1)
      logs `shouldBe` ["環境変数HTTPS_PROXYが必要です"]
  it "HTTPS_PROXYが読めなくても、値をログに出さない" do
    finishing . withPipes $ \pipes -> do
      (result, logs) <-
        runCapturing
          ( runWith
              defaultSettings
              pipes.streams
              (variables [("HTTPS_PROXY", "user:secret@proxy")])
              ["forgejo.example", "22"]
          )
      result `shouldBe` Left (ExitFailure 1)
      logs `shouldBe` ["環境変数HTTPS_PROXYをURLとして読めません"]
  it "引数が足りなければ理由を出して1で終わる" do
    finishing . withPipes $ \pipes -> do
      (result, logs) <-
        runCapturing
          ( runWith
              defaultSettings
              pipes.streams
              (variables [("HTTPS_PROXY", proxyUrl)])
              ["forgejo.example"]
          )
      result `shouldBe` Left (ExitFailure 1)
      logs `shouldBe` ["引数は宛先のホストとポートの2つです: [\"forgejo.example\"]"]
