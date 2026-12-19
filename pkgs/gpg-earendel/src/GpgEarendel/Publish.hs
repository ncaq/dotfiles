-- | 公開鍵の配布。
--
-- `certificates.json`に書かれた全ての証明書を、それぞれに書かれた全ての送り先へ配る。
-- 元にするのは公開鍵のファイルだけで、主鍵の鍵束もパスフレーズも要らない。
--
-- どの送り先でも、送る前に載っているものと比べて、公開鍵のファイルにあるものが全て載っていれば何もしない。
-- 何度実行しても同じ結果になるので、副鍵をいくつか発行した後にまとめて実行すればよい。
module GpgEarendel.Publish
  ( PublishOptions (..)
  , Services (..)
  , defaultServices
  , publish
  , publishWith
  , publishAllWith
  ) where

import Data.Containers.ListUtils (nubOrd)
import Data.Map.Strict qualified as Map
import GpgEarendel.Certificate (Certificate (..), PublicKey (..))
import GpgEarendel.Issue.Record (readSingleCertificate)
import GpgEarendel.Publish.Declaration
  ( Declaration (..)
  , Declared (..)
  , Destination (..)
  , destinationName
  , readDeclaration
  )
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.GitHub (GitHubClient, ghClient, publishToGitHub)
import GpgEarendel.Publish.Keybase (KeybaseClient, keybaseClient, publishToKeybase)
import GpgEarendel.Publish.KeysOpenpgpOrg (publishToKeysOpenpgpOrg)
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import Himari

data PublishOptions = PublishOptions
  { dryRun :: Bool
  -- ^ 送る必要があるかを調べるだけで、何も送らない。
  , declaration :: FilePath
  -- ^ `key/certificates.json`のような、証明書と送り先を書いたファイル。
  }
  deriving stock (Eq, Show)

-- | 送り先と話すのに使うもの。
--
-- 本物は`defaultServices`で、テストでは偽のものへ差し替える。
data Services m = Services
  { gitHub :: GitHubClient m
  , keybase :: KeybaseClient m
  , keysOpenpgpOrg :: String
  -- ^ keys.openpgp.orgのURLの、パスより前の部分。
  }

-- | 本物の送り先。
--
-- `gh`と`keybase`は`PATH`から探す。
defaultServices :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Services m
defaultServices =
  Services
    { gitHub = ghClient "gh"
    , keybase = keybaseClient "keybase"
    , keysOpenpgpOrg = "https://keys.openpgp.org"
    }

-- | 全ての証明書を本物の全ての送り先へ配り、配れなかった組があれば最後に失敗にする。
publish :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => PublishOptions -> m ()
publish = publishWith defaultServices

-- | 全ての証明書を全ての送り先へ配り、配れなかった組があれば最後に失敗にする。
publishWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Services m -> PublishOptions -> m ()
publishWith services options = do
  results <- publishAllWith services options
  case [pair | (pair, Failed _) <- results] of
    [] -> pure ()
    failed -> throwM (PublishFailed failed)

-- | 全ての証明書を全ての送り先へ配り、組ごとの結果を返す。
--
-- 1つの組が失敗しても、残りの組は続ける。
-- 送り先は互いに関わりが無く、1つの障害で他へ配れなくなる理由が無いためである。
publishAllWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Services m -> PublishOptions -> m [((Text, Destination), Outcome)]
publishAllWith services options = do
  declaration <- readDeclaration options.declaration
  -- 送り始める前に全ての公開鍵のファイルを読んで、読めないものがあれば何も送らずに止まる。
  targets <- for (Map.toList declaration.certificates) \(name, declared) -> do
    let path = takeDirectory options.declaration </> declared.publicKey
    certificate <- readSingleCertificate path
    pure
      ( Target
          { name
          , path
          , fingerprint = certificate.primaryKey.fingerprint
          , keyId = certificate.primaryKey.keyId
          }
      , nubOrd declared.destinations
      )
  for [(target, destination) | (target, destinations) <- targets, destination <- destinations] $
    \(target, destination) -> do
      let heading = target.name <> "→" <> destinationName destination
      outcome <-
        either (Failed . displayException) id
          <$> tryAny (publishTo services options.dryRun destination target)
      case outcome of
        AlreadyCurrent -> logInfoN (heading <> ": 既に同じです")
        Updated -> logInfoN (heading <> ": 更新しました")
        WouldUpdate -> logInfoN (heading <> ": 更新が要ります(--dry-runなので送っていません)")
        Failed message -> logErrorN (heading <> ": 失敗しました\n" <> convert message)
      pure ((target.name, destination), outcome)

publishTo
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Services m -> Bool -> Destination -> Target -> m Outcome
publishTo services dryRun = \case
  GitHub -> publishToGitHub services.gitHub dryRun
  Keybase -> publishToKeybase services.keybase dryRun
  KeysOpenpgpOrg -> publishToKeysOpenpgpOrg services.keysOpenpgpOrg dryRun
