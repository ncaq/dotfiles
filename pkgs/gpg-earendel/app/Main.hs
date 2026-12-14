module Main (main) where

import GpgEarendel.Cli (run)
import Himari

main :: IO ()
main = runSimpleEnv (getArgs >>= run)
