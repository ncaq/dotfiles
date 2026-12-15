-- | 今の環境から集める、適用の仕方を決めるための事実。
--
-- 集めることと判別することを分けるのは、判別をテストで固定するためである。
module DotfilesInstall.Probe
  ( Probe (..)
  , probe
  ) where

import Himari
import System.Posix.Unistd (SystemID (..), getSystemID)

data Probe = Probe
  { isNixos :: Bool
  -- ^ `/etc/NIXOS`があるか。
  , isTermux :: Bool
  -- ^ 環境変数`TERMUX_VERSION`が空ではない値で設定されているか。
  , isMuse :: Bool
  -- ^ `/opt/muse`と`/opt/hatch`のディレクトリがどちらもあるか。
  --
  -- MuseのVMには公式に保証された目印が無いので、
  -- Museとはっきり名前の付いた`/opt/muse`を主にして、
  -- ランタイムの置き場所の`/opt/hatch`も揃っていることを確かめる。
  -- どちらもVMのイメージに含まれていて、
  -- 環境変数と違ってエージェント以外の経路から起動しても変わらない。
  -- `install.sh`もNixを用意する前に同じ材料で判定するので、変える時は揃える。
  , hostName :: Text
  -- ^ `uname`の`nodename`。`hostname`コマンドが出すものと同じ。
  , machineName :: Text
  -- ^ `uname`の`machine`。
  }
  deriving stock (Eq, Show)

-- | 今の環境を調べる。
probe :: (MonadIO m) => m Probe
probe =
  fromSystemId
    <$> doesFileExist "/etc/NIXOS"
    <*> ((`notElem` [Nothing, Just ""]) <$> lookupEnv "TERMUX_VERSION")
    <*> ((&&) <$> doesDirectoryExist "/opt/muse" <*> doesDirectoryExist "/opt/hatch")
    <*> liftIO getSystemID
 where
  -- `uname`は1回だけ呼んで、その結果から2つのフィールドを作る。
  fromSystemId isNixos isTermux isMuse systemId =
    Probe
      { isNixos
      , isTermux
      , isMuse
      , hostName = convert systemId.nodeName
      , machineName = convert systemId.machine
      }
