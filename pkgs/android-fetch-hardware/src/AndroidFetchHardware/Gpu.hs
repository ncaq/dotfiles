-- | GPUの名前の読み方。
module AndroidFetchHardware.Gpu
  ( glesLine
  ) where

import AndroidFetchHardware.Parser (Parser)
import Himari
import Text.Megaparsec (takeWhile1P)
import Text.Megaparsec.Char (string)

-- | `dumpsys SurfaceFlinger`の
-- `GLES: Qualcomm, Adreno (TM) 830, OpenGL ES 3.2 V@0800.64.8 (GIT@...)`の行から、
-- ベンダとGPUの名前を`Qualcomm Adreno (TM) 830`として読む。
glesLine :: Parser Text
glesLine = (\vendor renderer -> vendor <> " " <> renderer) <$> (string "GLES: " *> field) <*> field
 where
  field = takeWhile1P Nothing (/= ',') <* string ", "
