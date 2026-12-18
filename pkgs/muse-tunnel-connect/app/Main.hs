module Main (main) where

import Himari
import MuseTunnelConnect.Cli (run)

main :: IO ()
main = runSimpleEnv run
