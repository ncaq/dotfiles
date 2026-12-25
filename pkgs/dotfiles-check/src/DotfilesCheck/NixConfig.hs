-- | 子のnixのプロセスへ環境変数`NIX_CONFIG`で渡す設定の調整。
--
-- `package.nix`のラッパは、flakeの`nixConfig`のsubstituterと公開鍵を`NIX_CONFIG`へ足している。
-- 公開鍵の設定は、nix-daemonに信頼されているクライアントにしか許されていない。
-- セルフホステッドランナのように信頼されていないクライアントが渡すと、
-- nixのプロセスを起動するたびに無視したという警告が出て、ログが埋まる。
-- その時に検証に使われる公開鍵はnix-daemonの側の設定(`nixos/core/nix-daemon.nix`)にあるので、
-- 渡さなくても失うものは無い。
-- 信頼されているクライアントでは、渡した公開鍵が実際に検証に使われるので、そのまま渡す。
module DotfilesCheck.NixConfig
  ( dropTrustedPublicKeys
  , restrictNixConfig
  , storeDistrustsClient
  ) where

import Data.Char (isSpace)
import Data.Text qualified as T
import DotfilesCheck.Failure (NixConfigFailure (..))
import Himari

-- | `nix.conf`の書式の設定から、信頼する公開鍵を決める行を取り除く。
--
-- 他の行は、空行やコメントも含めてそのまま残す。
dropTrustedPublicKeys :: Text -> Text
dropTrustedPublicKeys = T.intercalate "\n" . filter (not . setsTrustedPublicKeys) . T.splitOn "\n"
 where
  setsTrustedPublicKeys line =
    T.takeWhile (\c -> not (isSpace c) && c /= '=') (T.stripStart line)
      `elem` ["trusted-public-keys", "extra-trusted-public-keys"]

-- | `nix store info --json`の出力から、ストアがこのクライアントを信頼していないと答えたかを読む。
--
-- 信頼しているかを答えないストアは`trusted`を出さないので、信頼していないとは扱わない。
storeDistrustsClient :: LazyByteString -> Either String Bool
storeDistrustsClient content = do
  StoreInfo trusted <- eitherDecode content
  pure (trusted == Just False)

-- | `nix store info --json`の出力のうち、使う部分。
newtype StoreInfo = StoreInfo (Maybe Bool)

instance FromJSON StoreInfo where
  parseJSON = withObject "StoreInfo" \o -> StoreInfo <$> o .:? "trusted"

-- | ストアがこのクライアントを信頼していない時に、
-- このプロセスと子のプロセスの`NIX_CONFIG`から、信頼する公開鍵を決める行を取り除く。
restrictNixConfig :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => m ()
restrictNixConfig = do
  inherited <- lookupEnv "NIX_CONFIG"
  for_ inherited \original -> do
    let restricted = convert (dropTrustedPublicKeys (convert original))
    unless (restricted == original) do
      -- 信頼されているかを問い合わせる`nix`も、公開鍵の行があると同じ警告を出すので、
      -- 取り除いてから問い合わせて、信頼されていた時に戻す。
      setEnv "NIX_CONFIG" restricted
      (code, out) <- readProcessStdout (proc "nix" ["store", "info", "--json"])
      unless (code == ExitSuccess) (throwM code)
      distrusted <- either (throwM . StoreInfoUnreadable) pure (storeDistrustsClient out)
      if distrusted
        then
          logInfoN
            "nix-daemonに信頼されていないクライアントなので、公開鍵の設定は子のnixへ渡しません"
        else setEnv "NIX_CONFIG" original
