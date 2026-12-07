-- | `nix path-info`の出力の読み取りのテスト。
--
-- キャッシュへ問い合わせる部分は、Nixとネットワークが要るのでここでは確かめない。
module Spec.CacheSpec (tests) where

import Fixture (closure, path)
import Himari
import NvdPrDiff.Cache
import NvdPrDiff.Failure (CacheFailure (..))
import Test.Sandwich

tests :: TopSpec
tests = describe "decodeClosure" do
  -- 使わない項目も、実際の出力と同じように付けておく。
  it "storeパスをキーにした形式1の出力を読む" do
    root <- path "a-top-1"
    expected <-
      closure "a-top-1" [("a-top-1", 100, ["a-top-1", "b-foo-1.0"]), ("b-foo-1.0", 250, [])]
    decodeClosure
      root
      ( encode
          [aesonQQ|{
            "/nix/store/a-top-1": {
              "ca": null,
              "compression": "zstd",
              "deriver": "/nix/store/z-top-1.drv",
              "narHash": "sha256-CBZ7fqmHyvHn0LsS7xRVK2tO/g0SblcS+ZtGzl9n+RA=",
              "narSize": 100,
              "references": ["/nix/store/a-top-1", "/nix/store/b-foo-1.0"],
              "registrationTime": null,
              "signatures": ["niks3-public.ncaq.net-1:c2lnbmF0dXJl"],
              "storeDir": "/nix/store",
              "ultimate": false,
              "url": "nar/047rcxgwwilvz495fvhj1pz4wsrbalafy4mvs3kz3jl7m5z7n5h8.nar.zst",
              "version": 1
            },
            "/nix/store/b-foo-1.0": {
              "narSize": 250,
              "references": []
            }
          }|]
      )
      >>= (`shouldBe` expected)
  it "根が出力に無ければ、その根を報告する" do
    root <- path "a-top-1"
    try
      ( decodeClosure
          root
          (encode [aesonQQ|{"/nix/store/b-foo-1.0": {"narSize": 250, "references": []}}|])
      )
      >>= (`shouldBe` Left (ClosureRootMissing root))
  it "JSONとして読めない出力は、根を持つ失敗にする" do
    root <- path "a-top-1"
    decodeClosure root "error: path is not valid"
      `shouldThrow` \case
        ClosureUnreadable failed _ -> failed == root
        _ -> False
  it "storeパスではないキーがあれば、根を持つ失敗にする" do
    root <- path "a-top-1"
    decodeClosure root (encode [aesonQQ|{"a-top-1": {"narSize": 100, "references": []}}|])
      `shouldThrow` \case
        ClosureUnreadable failed _ -> failed == root
        _ -> False
