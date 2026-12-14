-- | OpenPGPが番号で表す値と、その名前。
--
-- gpgの出力は番号だけなので、検索して読めるように名前を添える。
-- 番号はRFC 9580とRFC 4880の表による。
-- 知らない番号でも失敗にはせず、名前を`null`にして番号だけを残す。
module GpgEarendel.Named
  ( Named (..)
  , publicKeyAlgorithm
  , hashAlgorithm
  , symmetricAlgorithm
  , compressionAlgorithm
  , aeadAlgorithm
  , signatureClass
  , revocationReason
  ) where

import Himari

data Named = Named
  { id :: Int
  , name :: Maybe Text
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Named

named :: [(Int, Text)] -> Int -> Named
named table n = Named{id = n, name = lookup n table}

publicKeyAlgorithm :: Int -> Named
publicKeyAlgorithm =
  named
    [ (1, "RSA")
    , (2, "RSA-E")
    , (3, "RSA-S")
    , (16, "Elgamal")
    , (17, "DSA")
    , (18, "ECDH")
    , (19, "ECDSA")
    , (20, "Elgamal-S")
    , (22, "EdDSA")
    , (25, "X25519")
    , (26, "X448")
    , (27, "Ed25519")
    , (28, "Ed448")
    ]

hashAlgorithm :: Int -> Named
hashAlgorithm =
  named
    [ (1, "MD5")
    , (2, "SHA1")
    , (3, "RIPEMD160")
    , (8, "SHA256")
    , (9, "SHA384")
    , (10, "SHA512")
    , (11, "SHA224")
    , (12, "SHA3-256")
    , (14, "SHA3-512")
    ]

symmetricAlgorithm :: Int -> Named
symmetricAlgorithm =
  named
    [ (0, "Plaintext")
    , (1, "IDEA")
    , (2, "3DES")
    , (3, "CAST5")
    , (4, "Blowfish")
    , (7, "AES128")
    , (8, "AES192")
    , (9, "AES256")
    , (10, "Twofish")
    , (11, "Camellia128")
    , (12, "Camellia192")
    , (13, "Camellia256")
    ]

compressionAlgorithm :: Int -> Named
compressionAlgorithm =
  named
    [ (0, "Uncompressed")
    , (1, "ZIP")
    , (2, "ZLIB")
    , (3, "BZip2")
    ]

aeadAlgorithm :: Int -> Named
aeadAlgorithm =
  named
    [ (1, "EAX")
    , (2, "OCB")
    , (3, "GCM")
    ]

-- | 署名の種類。
--
-- Nixから文字列で比べやすいように、名前はcamelCaseにする。
signatureClass :: Int -> Named
signatureClass =
  named
    [ (0x00, "binaryDocument")
    , (0x01, "textDocument")
    , (0x02, "standalone")
    , (0x10, "genericCertification")
    , (0x11, "personaCertification")
    , (0x12, "casualCertification")
    , (0x13, "positiveCertification")
    , (0x18, "subkeyBinding")
    , (0x19, "primaryKeyBinding")
    , (0x1f, "directKey")
    , (0x20, "keyRevocation")
    , (0x28, "subkeyRevocation")
    , (0x30, "certificationRevocation")
    , (0x40, "timestamp")
    , (0x50, "thirdPartyConfirmation")
    ]

-- | 失効の理由。
revocationReason :: Int -> Named
revocationReason =
  named
    [ (0x00, "noReason")
    , (0x01, "superseded")
    , (0x02, "compromised")
    , (0x03, "retired")
    , (0x20, "userIdInvalid")
    ]
