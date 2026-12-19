-- | pinentryへ知らせる、端末の情報。
module GpgEarendel.Pinentry.Terminal
  ( terminalOptions
  ) where

import Data.List qualified as L
import Himari

-- | cursesのpinentryが端末を開けるように、端末と文字コードを知らせるオプション。
--
-- pinentryの標準入出力はこちらとのやり取りに使うので、端末は名前で渡す必要がある。
-- 画面のpinentryは`DISPLAY`のような環境変数をそのまま受け継ぐ。
terminalOptions :: (MonadUnliftIO m) => m [Text]
terminalOptions = do
  gpgTty <- lookupEnv "GPG_TTY"
  -- 標準入力が端末なら、`/proc/self/fd/0`はその端末を指す。
  stdinTarget <- preview _Right <$> tryIO (getSymbolicLinkTarget "/proc/self/fd/0")
  term <- lookupEnv "TERM"
  locale <- asum <$> traverse lookupEnv ["LC_ALL", "LC_CTYPE", "LANG"]
  let tty = find ("/dev/" `L.isPrefixOf`) (catMaybes [gpgTty, stdinTarget])
  pure
    ( catMaybes
        [ ("ttyname=" <>) . convert <$> tty
        , ("ttytype=" <>) . convert <$> term
        , ("lc-ctype=" <>) . convert <$> locale
        ]
    )
