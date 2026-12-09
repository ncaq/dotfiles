-- | 使えるメモリの調べ方のテスト。
module Spec.MemorySpec (tests) where

import DotfilesCheck.Memory
import Himari
import Test.Sandwich

-- | cgroupのファイルシステムの代わりのディレクトリに、`memory.max`を書く。
writeMax :: (MonadIO m) => FilePath -> FilePath -> ByteString -> m ()
writeMax root cgroup content = do
  createDirectoryIfMissing True (root </> cgroup)
  writeBinaryFile (root </> cgroup </> "memory.max") content

tests :: TopSpec
tests = do
  describe "parseMemTotal" do
    it "MemTotalの行からKiBの値を読む" do
      parseMemTotal "MemTotal:       98250000 kB\nMemFree:         1234567 kB\n"
        `shouldBe` Just 98250000
    it "MemTotalが先頭の行でなくても読む" do
      parseMemTotal "MemFree:         1234567 kB\nMemTotal:       98250000 kB\n"
        `shouldBe` Just 98250000
    it "MemTotalの行が無ければ読めない" do
      parseMemTotal "MemFree:         1234567 kB\n" `shouldBe` Nothing
  describe "parseCgroupPath" do
    it "cgroup v2の行からパスを読む" do
      parseCgroupPath "0::/system.slice/github-runner.service\n"
        `shouldBe` Just "/system.slice/github-runner.service"
    it "cgroup v1の行は飛ばす" do
      parseCgroupPath "1:name=systemd:/legacy\n0::/user.slice\n" `shouldBe` Just "/user.slice"
    it "パスの中の`:`をそのまま読む" do
      parseCgroupPath "0::/a:b\n" `shouldBe` Just "/a:b"
    it "cgroup v2の行が無ければ読めない" do
      parseCgroupPath "1:name=systemd:/legacy\n" `shouldBe` Nothing
  describe "parseMemoryMax" do
    it "バイトの値を読む" do
      parseMemoryMax "34359738368\n" `shouldBe` Just 34359738368
    it "上限が無い時のmaxは上限として読まない" do
      parseMemoryMax "max\n" `shouldBe` Nothing
  describe "cgroupDirectories" do
    it "自分のcgroupからルートまでを深い方から順に返す" do
      cgroupDirectories "/sys/fs/cgroup" "/system.slice/runner.service"
        `shouldBe` [ "/sys/fs/cgroup/system.slice/runner.service"
                   , "/sys/fs/cgroup/system.slice"
                   , "/sys/fs/cgroup"
                   ]
    it "ルートのcgroupではルートだけを返す" do
      cgroupDirectories "/sys/fs/cgroup" "/" `shouldBe` ["/sys/fs/cgroup"]
    it "パスが空でもルートだけを返す" do
      cgroupDirectories "/sys/fs/cgroup" "" `shouldBe` ["/sys/fs/cgroup"]
  describe "memoryLimit" do
    it "上限が無ければ搭載メモリをそのまま使う" do
      memoryLimit 98250000 [] `shouldBe` 98250000
    it "搭載メモリより小さい上限があれば、一番小さい上限をKiBにして使う" do
      memoryLimit 98250000 [64 * 1024 * 1024 * 1024, 32 * 1024 * 1024 * 1024]
        `shouldBe` (32 * 1024 * 1024)
    it "搭載メモリより大きい上限は使わない" do
      memoryLimit 1000 [64 * 1024 * 1024 * 1024] `shouldBe` 1000
  describe "readCgroupLimits" do
    it "自分のcgroupと祖先の上限を集めて、上限の無いcgroupとファイルの無いcgroupを飛ばす" do
      withSystemTempDirectory "dotfiles-check" \root -> do
        writeMax root "system.slice/runner.service/job" "max\n"
        writeMax root "system.slice/runner.service" "1024\n"
        writeMax root "system.slice" "4096\n"
        -- 祖先ではないcgroupの上限は読まない。
        writeMax root "user.slice" "1\n"
        readCgroupLimits root "/system.slice/runner.service/job" >>= (`shouldBe` [1024, 4096])
