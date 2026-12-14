-- | 設定を適用するコマンド。
module DotfilesInstall.SwitchCommand
  ( SwitchCommand (..)
  , switchCommand
  , commandLine
  ) where

import Data.Text (unwords)
import DotfilesInstall.Architecture (architectureSystem)
import DotfilesInstall.Platform (Platform (..))
import Himari hiding (unwords)

data SwitchCommand = SwitchCommand
  { program :: Text
  , arguments :: [Text]
  }
  deriving stock (Eq, Show)

-- | 環境の種類ごとの適用のコマンド。flakeは作業ディレクトリのものを指す。
switchCommand :: Platform -> SwitchCommand
switchCommand = \case
  NixOS hostName ->
    SwitchCommand "sudo" ["nixos-rebuild", "switch", "--flake", ".#" <> hostName]
  NixOnDroid ->
    SwitchCommand "nix-on-droid" ["switch", "--flake", "."]
  Codespaces ->
    SwitchCommand "home-manager" ["--flake", ".#codespaces", "switch"]
  HomeManager architecture ->
    SwitchCommand "home-manager" ["--flake", ".#" <> architectureSystem architecture, "switch"]

-- | ログに出すための1行の表記。
commandLine :: SwitchCommand -> Text
commandLine command = unwords (command.program : command.arguments)
