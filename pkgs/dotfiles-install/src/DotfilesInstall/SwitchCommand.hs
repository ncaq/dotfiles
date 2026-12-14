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
    SwitchCommand
      "sudo"
      (["nixos-rebuild", "switch", "--flake", ".#" <> hostName] <> acceptFlakeConfig)
  NixOnDroid ->
    SwitchCommand "nix-on-droid" (["switch", "--flake", "."] <> acceptFlakeConfig)
  Codespaces ->
    SwitchCommand "home-manager" (["--flake", ".#codespaces", "switch"] <> acceptFlakeConfig)
  HomeManager architecture ->
    SwitchCommand
      "home-manager"
      (["--flake", ".#" <> architectureSystem architecture, "switch"] <> acceptFlakeConfig)

-- | このリポジトリのflakeの`nixConfig`を確認せずに受け入れる。
-- 書いてあるキャッシュは信用してよいものだけなので、確認は要らない。
-- 受け入れないと、端末がある時は受け入れるかを尋ねて、
-- devcontainerの`postCreateCommand`のように答える人のいない端末では止まったままになる。
-- どの適用のコマンドも`--option`をNixへそのまま渡すので、この形で揃える。
acceptFlakeConfig :: [Text]
acceptFlakeConfig = ["--option", "accept-flake-config", "true"]

-- | ログに出すための1行の表記。
commandLine :: SwitchCommand -> Text
commandLine command = unwords (command.program : command.arguments)
