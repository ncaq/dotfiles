-- | このプロセスが使えるメモリ。
--
-- 搭載メモリと、自分のcgroupから上へ辿って見つかるメモリの上限のうち、一番小さいものである。
--
-- cgroupの上限が効くのはセルフホステッドランナである。
-- `/proc/meminfo`にはホストの搭載メモリがそのまま見えるので、
-- ランナのサービスに掛かっている上限(`nixos/host/seminar/github-runner/github-runner-x64.nix`)を読まないと、
-- 上限より大きな予算でワーカを動かして、評価の途中でOOMで殺される。
-- 手元とGitHubホステッドのランナには上限が無く、搭載メモリがそのまま使えるメモリになる。
module DotfilesCheck.Memory
  ( readMemoryLimit
  , readCgroupLimits
  , memoryLimit
  , cgroupDirectories
  , parseMemTotal
  , parseCgroupPath
  , parseMemoryMax
  ) where

import Data.List qualified as L
import Data.Text qualified as T
import Data.Text.IO.Utf8 qualified
import DotfilesCheck.Failure (MemoryFailure (..))
import Himari
import Text.Megaparsec (Parsec, parseMaybe, takeRest)
import Text.Megaparsec.Char (hspace, hspace1, space, string)
import Text.Megaparsec.Char.Lexer (decimal)

type Parser = Parsec Void Text

-- | このプロセスが使えるメモリ(KiB)を調べる。
--
-- 搭載メモリを読めない時は`MemTotalNotFound`を投げる。
readMemoryLimit :: (MonadThrow m, MonadUnliftIO m) => m Natural
readMemoryLimit = do
  total <- readText "/proc/meminfo" >>= maybe (throwM MemTotalNotFound) pure . parseMemTotal
  -- cgroup v2の行が無い時は、ルートのcgroupにいるものとして扱う。
  cgroup <- fromMaybe "" . parseCgroupPath <$> readText "/proc/self/cgroup"
  memoryLimit total <$> readCgroupLimits "/sys/fs/cgroup" cgroup

-- | cgroupのファイルシステムのルートと、自分のcgroupのパスから、
-- 自分のcgroupと祖先に掛かっているメモリの上限(バイト)を集める。
--
-- `memory.max`が無いcgroupや、読めないcgroupや、上限が無いcgroupは飛ばす。
readCgroupLimits :: (MonadUnliftIO m) => FilePath -> FilePath -> m [Natural]
readCgroupLimits root cgroup = catMaybes <$> traverse readMax (cgroupDirectories root cgroup)
 where
  readMax directory =
    either (const Nothing) parseMemoryMax <$> tryIO (readText (directory </> "memory.max"))

readText :: (MonadIO m) => FilePath -> m Text
readText = liftIO . Data.Text.IO.Utf8.readFile

-- | 搭載メモリ(KiB)と、cgroupの上限(バイト)の一覧から、使えるメモリ(KiB)を決める。
memoryLimit :: Natural -> [Natural] -> Natural
memoryLimit total = foldl' min total . fmap (`div` 1024)

-- | cgroupのファイルシステムのルートと、cgroupのパスから、
-- そのcgroupとその祖先のディレクトリを、深い方から順に返す。
--
-- 最後はルート自身になる。
cgroupDirectories :: FilePath -> FilePath -> [FilePath]
cgroupDirectories root cgroup =
  foldl' (</>) root <$> reverse (L.inits (filter (/= "/") (splitDirectories cgroup)))

-- | `/proc/meminfo`の中身から、搭載メモリ(KiB)を読む。
--
-- `MemTotal:       98250000 kB`のような行を探す。
parseMemTotal :: Text -> Maybe Natural
parseMemTotal = listToMaybe . mapMaybe (parseMaybe memTotal) . T.lines
 where
  memTotal :: Parser Natural
  memTotal = string "MemTotal:" *> hspace1 *> decimal <* hspace1 <* string "kB" <* hspace

-- | `/proc/self/cgroup`の中身から、cgroup v2での自分のcgroupのパスを読む。
--
-- 行は`階層のID:コントローラ:パス`の形で、
-- cgroup v2の行は階層のIDが0でコントローラが空なので、`0::/user.slice`のようになる。
parseCgroupPath :: Text -> Maybe FilePath
parseCgroupPath = listToMaybe . mapMaybe (parseMaybe unified) . T.lines
 where
  unified :: Parser FilePath
  unified = convert <$> (string "0::" *> takeRest)

-- | `memory.max`の中身から、メモリの上限(バイト)を読む。
--
-- 上限が無い時は`max`と書かれているので、`Nothing`にする。
parseMemoryMax :: Text -> Maybe Natural
parseMemoryMax = parseMaybe (decimal <* space :: Parser Natural)
