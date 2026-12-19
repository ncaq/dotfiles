-- | 副鍵の発行と秘密鍵の書き出しの失敗。
module GpgEarendel.Issue.Error
  ( IssueError (..)
  ) where

import GpgEarendel.Subkey (Capability, usageArgument)
import Himari

data IssueError
  = -- | 発行も割り当ても頼まれていない。
    NothingToIssue
  | -- | 同じ能力が2回書かれている。
    DuplicatedCapability Capability
  | -- | 公開鍵のファイルの証明書が1つではない。
    NotSingleCertificate FilePath Int
  | -- | 公開鍵のファイルが既にJSONである。
    PublicKeyIsJson FilePath
  | -- | holderが`holders.json`に載っていない。
    UnknownHolder Text
  | -- | 公開鍵のファイルにある副鍵の状態が、主鍵の鍵束より新しい。
    StaleOffline [Text]
  | -- | 主鍵の鍵束に、どのholderにも載っていない副鍵がある。
    Undistributed [Text]
  | -- | 割り当てるように頼まれた鍵が、主鍵の鍵束の失効していない副鍵に無い。
    AdoptNotFound [Text]
  | -- | 失効していない暗号の副鍵が無い。
    NoEncryptionSubkey
  | -- | holderが、主鍵の鍵束から書き出せる副鍵を持っていない。
    NothingToExport Text
  deriving stock (Eq, Show)

instance Exception IssueError where
  displayException = \case
    NothingToIssue ->
      "することがありません。--capabilityか--with-encryptか--adoptを指定してください"
    DuplicatedCapability capability ->
      "同じ能力の副鍵を一度に2つは発行しません: " <> usageArgument capability
    NotSingleCertificate path count ->
      path <> "の証明書が1つではありません: " <> show count <> "個"
    PublicKeyIsJson path -> path <> "はJSONです。公開鍵のファイルを指定してください"
    UnknownHolder holder ->
      convert holder
        <> "はholders.jsonに載っていません。新しく足すなら--create-holderを付けてください"
    StaleOffline fingerprints ->
      "公開鍵のファイルにある副鍵の状態が、主鍵の鍵束にありません。"
        <> "このまま書き出すと公開鍵のファイルが古い状態に戻ります: "
        <> unwords (fmap convert fingerprints)
    Undistributed fingerprints ->
      "主鍵の鍵束に、どのholderにも載っていない副鍵があります。"
        <> "前の発行が途中で止まったのかもしれません。"
        <> "--adoptでholderへ割り当てるか、失効させてください: "
        <> unwords (fmap convert fingerprints)
    AdoptNotFound fingerprints ->
      "主鍵の鍵束の失効していない副鍵にありません: " <> unwords (fmap convert fingerprints)
    NoEncryptionSubkey -> "失効していない暗号の副鍵がありません"
    NothingToExport holder ->
      convert holder <> "は、主鍵の鍵束から書き出せる副鍵を持っていません"
