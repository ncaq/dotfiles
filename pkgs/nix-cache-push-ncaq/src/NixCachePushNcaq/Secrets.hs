-- | シークレットファイルからの認証トークンの取り出し。
module NixCachePushNcaq.Secrets
  ( authTokenFrom
  ) where

import Himari
import NixCachePushNcaq.AuthToken (AuthToken)
import NixCachePushNcaq.Failure (SecretsFailure (..))
import NixCachePushNcaq.SecretKey (SecretKey)
import NixCachePushNcaq.Sops (Sops (..))

-- | シークレットファイルがあるかを確かめてから、`Sops`で認証トークンを復号する。
--
-- 無ければ`sops`を呼ぶ前に`SecretsFileNotFound`を投げて、
-- `sops`の説明より先に、どのファイルを探したかを知らせる。
authTokenFrom :: (MonadIO m, MonadThrow m) => Sops m -> SecretKey -> FilePath -> m AuthToken
authTokenFrom sops key path = do
  exists <- doesFileExist path
  unless exists (throwM (SecretsFileNotFound path))
  sops.extract key path
