module Main (main) where

import AndroidFetchHardware.Cli (run)
import Himari

main :: IO ()
main = runSimpleEnv run
