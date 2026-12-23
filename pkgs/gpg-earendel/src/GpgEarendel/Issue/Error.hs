-- | 副鍵の発行と秘密鍵の書き出しの失敗。
module GpgEarendel.Issue.Error
  ( IssueError (..)
  ) where

import GpgEarendel.Status (Novelty (..), noveltyName)
import GpgEarendel.Subkey (Capability, usageArgument)
import Himari

data IssueError
  = NothingToIssue
  | DuplicatedCapability Capability
  | NotSingleCertificate FilePath Int
  | PublicKeyIsJson FilePath
  | UnknownHolder Text
  | StaleOffline [Novelty]
  | Undistributed [Text]
  | AdoptNotFound [Text]
  | NoEncryptionSubkey
  | NothingToExport Text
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
    StaleOffline novelties ->
      "公開鍵のファイルにあるものが、主鍵の鍵束にありません。"
        <> "主鍵の鍵束が古い写しではないかを確かめてください。"
        <> "このまま進めると公開鍵のファイルが古い状態に戻ります。主鍵の鍵束に無いもの: "
        <> unwords (fmap noveltyName novelties)
    Undistributed fingerprints ->
      "主鍵の鍵束に、どのholderにも載っていない副鍵があります。"
        <> "前の発行が途中で止まったのかもしれません。"
        <> "--adoptでholderへ割り当てるか、失効させてください: "
        <> unwords (fmap convert fingerprints)
    AdoptNotFound fingerprints ->
      "主鍵の鍵束の、失効も期限切れもしていない副鍵にありません: "
        <> unwords (fmap convert fingerprints)
    NoEncryptionSubkey -> "失効も期限切れもしていない暗号の副鍵がありません"
    NothingToExport holder ->
      convert holder <> "は、主鍵の鍵束から書き出せる副鍵を持っていません"
