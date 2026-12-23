-- | Gitの設定から読んだリモートの名前。
module GitRepoSubscribe.RemoteName
  ( RemoteName
  , parseRemoteName
  , remoteNameText
  ) where

import GitRepoSubscribe.Failure (RemoteNameError (..))
import GitRepoSubscribe.RefNamePart (isValidRefNamePart)
import Himari

-- | `git remote add`が受け付ける、設定に名前の付いたリモート。
--
-- 後続の`git fetch`のrefspecへ埋め込むので、検証を通った値しか作れないようにする。
--
-- Gitは`-`で始まる名前も受け付けるので、
-- 引数として渡す時は`--`の後ろに置いてオプションと取り違えさせない。
newtype RemoteName = RemoteName Text
  deriving stock (Eq, Show)

remoteNameText :: RemoteName -> Text
remoteNameText (RemoteName value) = value

-- | リモートの名前を`git remote add`と同じ規則で検証する。
--
-- Gitは`refs/remotes/<name>/`の下に追跡refを置ける名前を受け付ける。
-- 埋め込む位置が参照名の途中なので、参照名の全体にだけ掛かる規則は無い。
--
-- ブランチの追跡先に書ける`.`やURLは名前ではないので、この検証に落ちる。
parseRemoteName :: Text -> Either RemoteNameError RemoteName
parseRemoteName value
  | isValidRefNamePart value = Right (RemoteName value)
  | otherwise = Left (RemoteNameError value)
