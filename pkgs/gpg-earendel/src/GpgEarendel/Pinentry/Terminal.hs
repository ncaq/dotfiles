-- | pinentryへ知らせる、端末の情報。
module GpgEarendel.Pinentry.Terminal
  ( terminalOptions
  , selectTty
  ) where

import Himari

-- | cursesのpinentryが端末を開けるように、端末と文字コードを知らせるオプション。
--
-- pinentryの標準入出力はこちらとのやり取りに使うので、端末は名前で渡す必要がある。
-- 画面のpinentryは`DISPLAY`のような環境変数をそのまま受け継ぐ。
terminalOptions :: (MonadUnliftIO m) => m [Text]
terminalOptions = do
  gpgTty <- lookupEnv "GPG_TTY"
  stdinIsTerminal <- hIsTerminalDevice stdin
  -- 標準入力が端末なら、`/proc/self/fd/0`はその端末を指す。
  stdinTarget <- preview _Right <$> tryIO (getSymbolicLinkTarget "/proc/self/fd/0")
  term <- lookupEnv "TERM"
  locale <- asum <$> traverse lookupEnv ["LC_ALL", "LC_CTYPE", "LANG"]
  pure
    ( catMaybes
        [ ("ttyname=" <>) . convert <$> selectTty stdinIsTerminal stdinTarget gpgTty
        , ("ttytype=" <>) . convert <$> term
        , ("lc-ctype=" <>) . convert <$> locale
        ]
    )

-- | pinentryに開かせる端末を選ぶ。
--
-- 標準入力が端末ならそれを使い、端末でない時だけ`GPG_TTY`を使う。
-- tmuxの中では、親のシェルから受け継いだ古い`GPG_TTY`が、今の端末とは別の端末を指していることがある。
-- そちらを優先すると、cursesの画面が別の端末に出るか、開けずに失敗する。
--
-- 端末かどうかは、標準入力が指しているものの名前では決めない。
-- スクリプトやエディタから起動されると標準入力は`/dev/null`になり、
-- `/dev`の下にあっても端末としては開けないためである。
selectTty
  :: Bool
  -- ^ 標準入力が端末か。
  -> Maybe FilePath
  -- ^ 標準入力が指しているもの。
  -> Maybe FilePath
  -- ^ `GPG_TTY`の値。
  -> Maybe FilePath
selectTty stdinIsTerminal stdinTarget gpgTty
  | stdinIsTerminal = stdinTarget <|> gpgTty
  | otherwise = gpgTty
