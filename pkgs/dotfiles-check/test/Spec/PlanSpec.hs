-- | 評価に使うメモリとワーカ数の割り振りのテスト。
module Spec.PlanSpec (tests) where

import DotfilesCheck.Plan
import Himari
import Test.Sandwich

-- | GiBをKiBにする。
gib :: Natural -> Natural
gib = (* (1024 * 1024))

tests :: TopSpec
tests = describe "planEvaluation" do
  it "使えるメモリの半分を予算にして、3400MiBごとにワーカを1つにする" do
    planEvaluation EvaluateAndBuild (gib 32) 32 `shouldBe` Plan{workers = 4, maxMemoryMib = 4096}
  it "評価だけを行う時は、使えるメモリの4分の3を予算にする" do
    planEvaluation EvaluateOnly (gib 16) 32 `shouldBe` Plan{workers = 3, maxMemoryMib = 4096}
  it "ワーカ1つあたりの取り分は、ワーカ数との積が予算を超えないようにする" do
    planEvaluation EvaluateAndBuild (gib 30) 32 `shouldBe` Plan{workers = 4, maxMemoryMib = 3840}
  it "ワーカ数はCPUスレッド数を超えない" do
    planEvaluation EvaluateAndBuild (gib 64) 2 `shouldBe` Plan{workers = 2, maxMemoryMib = 16384}
  it "予算が小さくてもワーカを3つより減らさずに、予算を分ける" do
    planEvaluation EvaluateAndBuild (gib 16) 32 `shouldBe` Plan{workers = 3, maxMemoryMib = 2730}
  it "CPUスレッド数が1つならワーカを1つにして、予算を全て渡す" do
    planEvaluation EvaluateAndBuild (gib 2) 1 `shouldBe` Plan{workers = 1, maxMemoryMib = 1024}
