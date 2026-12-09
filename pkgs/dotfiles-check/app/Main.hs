module Main (main) where

import DotfilesCheck.Cli (run)
import Himari

main :: IO ()
main = runSimpleEnv (getArgs >>= run)
