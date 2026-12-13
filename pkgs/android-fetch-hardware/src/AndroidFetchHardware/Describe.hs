-- | 1つの端末の情報を、Markdownのリストの行として組み立てる。
--
-- 端末の中でfastfetchを動かすと、
-- nix-on-droidのprootの層を挟むので見えない情報が多く、
-- 出力を手で直す必要があった。
-- adbならAndroidが持っている値を直接読める。
--
-- 値が空か`null`の時は、その端末に無い値なので何も書かずにその行を省く。
module AndroidFetchHardware.Describe
  ( describe
  ) where

import AndroidFetchHardware.Adb (Serial, deviceShell, parseOrWarn, query)
import AndroidFetchHardware.Battery (batteryCapacity)
import AndroidFetchHardware.Cpu (clusters, formatClusters, socName)
import AndroidFetchHardware.Disk (dfRow, formatUsage)
import AndroidFetchHardware.Display (displayRow, formatDisplay)
import AndroidFetchHardware.Gpu (glesLine)
import AndroidFetchHardware.Memory (Meminfo (..), meminfo, nominalMemoryGb)
import AndroidFetchHardware.Os (oneUiVersion)
import AndroidFetchHardware.Size (formatKib)
import Data.Text qualified as T
import Himari

describe :: (MonadIO m, MonadLogger m) => Serial -> m [Text]
describe serial =
  concat
    <$> sequence
      [ one "Name" (setting "device_name")
      , one "Product" (setting "default_device_name")
      , one "Host" (props ["ro.product.manufacturer", "ro.product.model"])
      , one "OS" os
      , one "Kernel" (fmap ("Linux " <>) <$> deviceShell serial "uname -r")
      , one "CPU" cpu
      , one "GPU" gpu
      , memory
      , one "Disk (/data)" disk
      , displays
      , one "Battery" battery
      ]
 where
  item label value = "- " <> label <> ": " <> value
  one label action = foldMap (\value -> [item label value]) <$> action
  getprop name = deviceShell serial ("getprop " <> name)
  props names = joinWords <$> traverse getprop names
  -- 設定に値が無い時は`null`という文字列が返る。
  setting name =
    (>>= \value -> if value == "null" then Nothing else Just value)
      <$> deviceShell serial ("settings get global " <> name)

  os = do
    release <- getprop "ro.build.version.release"
    sdk <- getprop "ro.build.version.sdk"
    -- One UIの無い端末では値が空なので、値がある時だけ読む。
    oneUi <-
      getprop "ro.build.version.oneui"
        >>= maybe (pure Nothing) (parseOrWarn "getprop ro.build.version.oneui" oneUiVersion)
    pure do
      version <- release
      pure
        ( T.intercalate
            ", "
            ( catMaybes
                [ Just ("Android " <> version <> maybe "" (\level -> " (SDK " <> level <> ")") sdk)
                , ("One UI " <>) <$> oneUi
                ]
            )
        )

  cpu = do
    maker <- getprop "ro.soc.manufacturer"
    model <- getprop "ro.soc.model"
    -- 同じ型番でも`for Galaxy`のような派生があり、Qualcommではこの符号で区別できる。
    -- 他のメーカーのSoCではこのファイルを読めないので、Qualcommの時だけ読む。
    featureCode <-
      if maker == Just "QTI"
        then deviceShell serial "cat /sys/devices/soc0/feature_code"
        else pure Nothing
    let partNumber = (\part -> T.intercalate "-" (part : maybeToList featureCode)) <$> model
        known = partNumber >>= socName
    case (known, partNumber) of
      (Nothing, Just part) ->
        logWarnN (part <> " の商品名を知らないので型番で出します。socNamesに足してください")
      -- 型番が取れなかった時は、出せる型番が無いので何も知らせない。
      _ -> pure ()
    let soc = case (known, partNumber) of
          (Just name, Just part) -> Just (name <> " [" <> part <> "]")
          _ -> joinWords [maker, partNumber]
    -- 周波数を一緒に制御するコアをcpufreqのpolicyがまとめているので、policyごとに1行で読む。
    found <-
      query
        serial
        ( "cd /sys/devices/system/cpu/cpufreq && for p in policy*; do "
            <> "echo \"$(cat $p/cpuinfo_max_freq) $(cat $p/related_cpus)\"; done"
        )
        clusters
    pure (joinWords [soc, formatClusters <$> found])

  -- SurfaceFlingerが使っているドライバの自己申告を読む。
  gpu = query serial "dumpsys SurfaceFlinger | grep '^GLES: '" glesLine

  memory = do
    info <- query serial "cat /proc/meminfo" meminfo
    pure case info of
      Nothing -> []
      Just found ->
        item
          "Memory"
          (formatKib found.memTotal <> foldMap formatNominal (nominalMemoryGb found.memTotal))
          -- スワップを持たない端末では行ごと省く。
          : [item "Swap" (formatKib found.swapTotal) | found.swapTotal > 0]
  formatNominal gb = " (nominal " <> T.show gb <> " GB)"

  disk = do
    usage <- query serial "df -k /data" dfRow
    filesystem <- deviceShell serial "stat -f -c %T /data"
    pure (formatUsage <$> usage <*> filesystem)

  displays = do
    output <- deviceShell serial "dumpsys display | grep 'DisplayDeviceInfo{'"
    found <-
      catMaybes
        <$> traverse (parseOrWarn "dumpsys display" displayRow) (T.lines (fromMaybe "" output))
    pure case found of
      [single] -> [item "Display" (formatDisplay single)]
      many' -> zipWith numbered [1 :: Int ..] many'
  numbered index info = item ("Display " <> T.show index) (formatDisplay info)

  battery =
    fmap (\capacity -> T.show capacity <> " mAh")
      <$> query serial "dumpsys batterystats | grep 'Estimated battery capacity'" batteryCapacity

-- | 取れた値だけを空白で繋ぐ。全て取れなかった時は`Nothing`にする。
joinWords :: [Maybe Text] -> Maybe Text
joinWords parts = case catMaybes parts of
  [] -> Nothing
  found -> Just (T.unwords found)
