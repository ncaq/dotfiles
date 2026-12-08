module Main (main) where

import Himari
import Privilege (testOptionsParser)
import Spec qualified
import Test.Sandwich

main :: IO ()
main = runSandwichWithCommandLineArgs' defaultOptions testOptionsParser Spec.tests
