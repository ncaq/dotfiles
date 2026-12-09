-- | `niks3-run-ncaq`の、設定の読み取りから終了までのテスト。
module Spec.Niks3.RunSpec (tests) where

import Data.Text (isInfixOf)
import Data.Text.IO.Utf8 (readFile)
import Fixture (failingSops, recordingSops, runCapturing, variables, withSecretsFile)
import Himari hiding (readFile)
import NixCachePushNcaq.Failure (ConfigFailure (..))
import NixCachePushNcaq.Niks3.Run (Launcher (..), runWith)
import NixCachePushNcaq.Sops (Sops)
import Test.Sandwich

-- | 偽の起動が受け取った呼び出し。
data Launch = Launch
  { serverUrl :: Maybe String
  , tokenFile :: Maybe FilePath
  , token :: Maybe Text
  -- ^ 呼ばれた時点でトークンのファイルに書かれていた中身。
  , command :: String
  , arguments :: [String]
  }
  deriving stock (Eq, Show)

-- | 呼び出しを記録して、指定の終了コードで終える偽の起動。
recordingLauncher :: (MonadIO m) => IORef [Launch] -> ExitCode -> Launcher m
recordingLauncher calls exitCode =
  Launcher
    { launch = \added command arguments -> do
        let serverUrl = lookup "NIKS3_SERVER_URL" added
            tokenFile = lookup "NIKS3_AUTH_TOKEN_FILE" added
        token <- liftIO (traverse readFile tokenFile)
        exitCode <$ modifyIORef' calls (<> [Launch{..}])
    }

-- | シークレットファイルと一時ファイルの置き場所を指す、環境変数を引く関数。
--
-- 一時ファイルはシークレットファイルと同じディレクトリに置かせる。
secretsAt :: FilePath -> Text -> Maybe Text
secretsAt path =
  variables
    [ ("NIKS3_PUSH_NCAQ_SECRETS_FILE", convert path)
    , ("NIKS3_PUSH_NCAQ_SERVER_URL", "https://niks3.example.com/")
    , ("XDG_RUNTIME_DIR", convert (takeDirectory path))
    ]

-- | 一時ファイルの置き場所を、`XDG_RUNTIME_DIR`に渡したディレクトリに決めて`runWith`を呼ぶ。
runGiven
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Sops m
  -> Launcher m
  -> (Text -> Maybe Text)
  -> [String]
  -> m ()
runGiven sops launcher = runWith sops launcher (maybe (throwM (NoTmpfsDirectory [])) pure)

tests :: TopSpec
tests = describe "runWith" do
  it "宛先と、復号したトークンのファイルの場所を環境変数に足して、コマンドを実行する" do
    withSecretsFile \path -> do
      decrypts <- newIORef []
      launches <- newIORef []
      runCapturing
        ( runGiven
            (recordingSops decrypts)
            (recordingLauncher launches ExitSuccess)
            (secretsAt path)
            ["nix-fast-build", "--flake", ".#checks"]
        )
        >>= (`shouldBe` (Right (), []))
      readIORef decrypts >>= (`shouldBe` [("api_token", path)])
      calls <- readIORef launches
      fmap (\call -> (call.serverUrl, call.token, call.command, call.arguments)) calls
        `shouldBe` [
                     ( Just "https://niks3.example.com/"
                     , Just "token-example"
                     , "nix-fast-build"
                     , ["--flake", ".#checks"]
                     )
                   ]
      fmap (\call -> takeDirectory <$> call.tokenFile) calls `shouldBe` [Just (takeDirectory path)]
  it "コマンドが失敗したらトークンのファイルを消して、その終了コードで終わる" do
    withSecretsFile \path -> do
      decrypts <- newIORef []
      launches <- newIORef []
      runCapturing
        ( runGiven
            (recordingSops decrypts)
            (recordingLauncher launches (ExitFailure 3))
            (secretsAt path)
            ["false"]
        )
        >>= (`shouldBe` (Left (ExitFailure 3), []))
      listDirectory (takeDirectory path) >>= (`shouldBe` [takeFileName path])
  it "コマンドが無ければ復号せずに理由を出して1で終わる" do
    withSecretsFile \path -> do
      decrypts <- newIORef []
      launches <- newIORef []
      (result, logs) <-
        runCapturing
          ( runGiven
              (recordingSops decrypts)
              (recordingLauncher launches ExitSuccess)
              (secretsAt path)
              []
          )
      result `shouldBe` Left (ExitFailure 1)
      length logs `shouldBe` 1
      filter (isInfixOf "コマンド") logs `shouldBe` logs
      readIORef decrypts >>= (`shouldBe` [])
      readIORef launches >>= (`shouldBe` [])
  it "復号が失敗したらコマンドを実行せずに理由を出して1で終わる" do
    withSecretsFile \path -> do
      launches <- newIORef []
      (result, logs) <-
        runCapturing
          (runGiven failingSops (recordingLauncher launches ExitSuccess) (secretsAt path) ["true"])
      result `shouldBe` Left (ExitFailure 1)
      length logs `shouldBe` 1
      filter (isInfixOf (convert path)) logs `shouldBe` logs
      readIORef launches >>= (`shouldBe` [])
