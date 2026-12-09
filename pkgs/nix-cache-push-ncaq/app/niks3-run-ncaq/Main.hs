module Main (main) where

import Himari
import NixCachePushNcaq.Niks3.Run (run)

main :: IO ()
main = runSimpleEnv (getArgs >>= run)
