-- | 設定を適用する先の環境の種類。
module DotfilesInstall.Platform
  ( Platform (..)
  , detectPlatform
  ) where

import DotfilesInstall.Architecture (Architecture, parseArchitecture)
import DotfilesInstall.Probe (Probe (..))
import Himari

data Platform
  = -- | NixOS。そのホスト名。
    NixOS Text
  | -- | Termuxの上のNix-on-Droid。
    NixOnDroid
  | -- | GitHub Codespaces。home-managerだけを専用の構成で適用する。
    Codespaces
  | -- | その他のLinux。home-managerだけを適用する。
    HomeManager Architecture
  deriving stock (Eq, Show)

-- | 集めた事実から環境の種類を決める。
--
-- NixOS、Termux、Codespaces、その他の順に見る。
-- アーキテクチャを見るのはその他のLinuxの時だけなので、
-- それ以外では未対応のアーキテクチャでも失敗にしない。
-- Codespacesの構成はアーキテクチャごとに分けずにflakeの側で決める。
-- その他のLinuxで未対応なら`UnsupportedArchitecture`を投げる。
detectPlatform :: (MonadThrow m) => Probe -> m Platform
detectPlatform probe
  | probe.isNixos = pure (NixOS probe.hostName)
  | probe.isTermux = pure NixOnDroid
  | probe.isCodespaces = pure Codespaces
  | otherwise = HomeManager <$> parseArchitecture probe.machineName
