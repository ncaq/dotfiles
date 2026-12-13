-- | `dumpsys SurfaceFlinger`のGLESの行の読み方のテスト。
module Spec.GpuSpec (tests) where

import AndroidFetchHardware.Gpu (glesLine)
import AndroidFetchHardware.Parser (parsePrefix)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "glesLine" do
  it "ベンダとGPUの名前を読む" do
    parsePrefix glesLine "GLES: Qualcomm, Adreno (TM) 830, OpenGL ES 3.2 V@0800.64.8 (GIT@abcdef)"
      `shouldBe` Just "Qualcomm Adreno (TM) 830"
  it "ARMのGPUも読む" do
    parsePrefix glesLine "GLES: ARM, Mali-G1-Ultra MC12, OpenGL ES 3.2 v1.r54p0"
      `shouldBe` Just "ARM Mali-G1-Ultra MC12"
  it "GLESの行でなければ読まない" do
    parsePrefix glesLine "Vulkan: Qualcomm, Adreno (TM) 830, " `shouldBe` Nothing
