-- | コマンドライン引数の解釈と実行。
--
-- NetworkManagerのdispatcherスクリプトとして、デバイスのイベントごとに呼ばれる。
module WifiWiredExclusive.Cli
  ( run
  , runWith
  ) where

import Himari
import WifiWiredExclusive.Action (Action (..), requestedAction)
import WifiWiredExclusive.Device (parseDevices)
import WifiWiredExclusive.Nmcli (Nmcli (..), systemNmcli)
import WifiWiredExclusive.Plan (plan)

-- | 実際の`nmcli`で実行する。
run :: (MonadIO m, MonadLogger m) => [String] -> m ()
run = runWith systemNmcli

-- | `nmcli`の呼び出しを受け取って実行する。
--
-- 操作はベストエフォートで行う。
-- イベントと操作の間に状態が変わって失敗することがあるが、次のイベントで再評価される。
-- 失敗は記録だけ残して残りの操作を続ける。
runWith :: (MonadLogger m) => Nmcli m -> [String] -> m ()
runWith nmcli argv = case requestedAction argv of
  Just InterfaceUp -> reconcile
  Just InterfaceDown -> reconcile
  Nothing -> pure ()
 where
  reconcile = nmcli.listDevices >>= traverse_ attempt . plan . parseDevices
  attempt operation =
    nmcli.perform operation >>= \case
      ExitSuccess -> pure ()
      ExitFailure code ->
        logWarnN ("操作に失敗しました(終了コード" <> convert (show code) <> "): " <> convert (show operation))
