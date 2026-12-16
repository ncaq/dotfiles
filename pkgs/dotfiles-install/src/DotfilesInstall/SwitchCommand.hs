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
  , variables :: [(Text, Text)]
  -- ^ このプロセスの環境変数に足して渡す環境変数。同じ名前のものは置き換える。
  }
  deriving stock (Eq, Show)

-- | 環境の種類ごとの適用のコマンド。flakeは作業ディレクトリのものを指す。
switchCommand :: Platform -> SwitchCommand
switchCommand = \case
  NixOS hostName ->
    SwitchCommand
      "sudo"
      (["nixos-rebuild", "switch", "--flake", ".#" <> hostName] <> acceptFlakeConfig)
      []
  NixOnDroid ->
    SwitchCommand "nix-on-droid" (["switch", "--flake", "."] <> acceptFlakeConfig) []
  -- MuseのVMでは`USER`が設定されていないので、
  -- `home-manager`は`$USER`を参照したところで止まり、
  -- activationも`USER`と`home.username`が一致するかを確かめる。
  -- `flake.nix`の`homeInfo`でMuseの構成のユーザ名にしている`root`を渡す。
  Muse ->
    SwitchCommand
      "home-manager"
      (["--flake", ".#muse", "switch"] <> acceptFlakeConfig)
      [("USER", "root")]
  HomeManager architecture ->
    SwitchCommand
      "home-manager"
      (["--flake", ".#" <> architectureSystem architecture, "switch"] <> acceptFlakeConfig)
      []

-- | このリポジトリのflakeの`nixConfig`を確認せずに受け入れる。
-- 書いてあるキャッシュは信用してよいものだけなので、確認は要らない。
-- 受け入れないと、端末がある時は受け入れるかを尋ねて、
-- devcontainerの`postCreateCommand`のように答える人のいない端末では止まったままになる。
-- どの適用のコマンドも`--option`をNixへそのまま渡すので、この形で揃える。
acceptFlakeConfig :: [Text]
acceptFlakeConfig = ["--option", "accept-flake-config", "true"]

-- | ログに出すための1行の表記。
--
-- 足す環境変数があれば、シェルで書く時と同じく先頭に`名前=値`の形で並べる。
commandLine :: SwitchCommand -> Text
commandLine command =
  unwords
    ( ((\(name, value) -> name <> "=" <> value) <$> command.variables)
        <> (command.program : command.arguments)
    )
