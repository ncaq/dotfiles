-- | pinentryへ知らせる、端末の情報。
module GpgEarendel.Pinentry.Terminal
  ( terminalOptions
  , selectTty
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
  pure
    ( catMaybes
        [ ("ttyname=" <>) . convert <$> selectTty stdinTarget gpgTty
        , ("ttytype=" <>) . convert <$> term
        , ("lc-ctype=" <>) . convert <$> locale
        ]
    )

-- | pinentryに開かせる端末を選ぶ。
--
-- 標準入力が端末ならそれを使い、端末でない時だけ`GPG_TTY`を使う。
-- tmuxの中では、親のシェルから受け継いだ古い`GPG_TTY`が、今の端末とは別の端末を指していることがある。
-- そちらを優先すると、cursesの画面が別の端末に出るか、開けずに失敗する。
selectTty
  :: Maybe FilePath
  -- ^ 標準入力が指しているもの。
  -> Maybe FilePath
  -- ^ `GPG_TTY`の値。
  -> Maybe FilePath
selectTty stdinTarget gpgTty = find ("/dev/" `L.isPrefixOf`) (catMaybes [stdinTarget, gpgTty])
