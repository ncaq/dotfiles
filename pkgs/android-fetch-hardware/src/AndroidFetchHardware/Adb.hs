-- | `adb`の呼び出し。
--
-- 端末やAndroidのバージョンによって読めない値がある。
-- adbが失敗した時と出力を解釈できなかった時は、ログに理由を書いて`Nothing`を返す。
-- 呼ぶ側はその値の行だけを省く。
module AndroidFetchHardware.Adb
  ( Serial (..)
  , connectedDevices
  , deviceShell
  , query
  , parseOrWarn
  ) where

import AndroidFetchHardware.Parser (Parser, parsePrefix)
import Data.Text qualified as T
import Data.Text.Encoding.Error (lenientDecode)
import Data.Text.Lazy qualified as TL
import Data.Text.Lazy.Encoding qualified as TL
import Himari

-- | `adb devices`が返す、端末を指し示す識別子。
newtype Serial = Serial Text

-- | adbを実行して標準出力を返す。失敗した時は理由を書いて`Nothing`を返す。
adb :: (MonadIO m, MonadLogger m) => [Text] -> m (Maybe Text)
adb args = do
  (code, out, err) <- readProcess (proc "adb" (T.unpack <$> args))
  case code of
    ExitSuccess -> pure (Just (decode out))
    ExitFailure status -> do
      logWarnN
        ( T.unwords ("adb" : args)
            <> " が終了コード"
            <> T.show status
            <> "で失敗しました: "
            <> T.strip (decode err)
        )
      pure Nothing
 where
  -- 端末が返すバイト列がUTF-8として壊れていても、読める所までは読む。
  decode = TL.toStrict . TL.decodeUtf8With lenientDecode

-- | 操作を受け付ける状態で繋がっている端末の一覧。
connectedDevices :: (MonadIO m, MonadLogger m) => m [Serial]
connectedDevices = do
  output <- adb ["devices"]
  catMaybes <$> traverse device (drop 1 (T.lines (fromMaybe "" output)))
 where
  device row = case T.words row of
    [serial, "device"] -> pure (Just (Serial serial))
    (serial : status) -> do
      -- USBデバッグを許可していない端末は`unauthorized`になる。
      -- udevの設定が足りない時は`no permissions (...)`のように複数の語になる。
      logWarnN (serial <> " は " <> T.unwords status <> " の状態なので読めません")
      pure Nothing
    [] -> pure Nothing

-- | 端末の中でコマンドを実行する。空の出力は値が無いものとして扱う。
deviceShell :: (MonadIO m, MonadLogger m) => Serial -> Text -> m (Maybe Text)
deviceShell (Serial serial) command =
  (>>= nonEmpty . T.strip) <$> adb ["-s", serial, "shell", command]
 where
  nonEmpty text = if T.null text then Nothing else Just text

-- | 端末の中でコマンドを実行して、出力をパーサで読む。
query :: (MonadIO m, MonadLogger m) => Serial -> Text -> Parser a -> m (Maybe a)
query serial command parser =
  deviceShell serial command >>= maybe (pure Nothing) (parseOrWarn command parser)

-- | パーサで読む。読めなかった時は、どこから得た値かを添えて書いて`Nothing`を返す。
parseOrWarn :: (MonadLogger m) => Text -> Parser a -> Text -> m (Maybe a)
parseOrWarn source parser text = case parsePrefix parser text of
  Nothing -> do
    logWarnN (source <> " の出力を解釈できませんでした")
    pure Nothing
  found -> pure found
