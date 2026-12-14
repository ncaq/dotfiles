-- | gpgの鍵の一覧の出力から、証明書を組み立てる。
--
-- 読むのは`--with-colons --fixed-list-mode --with-keygrip --with-key-data --check-sigs`の出力である。
-- 欄の意味はGnuPGの`doc/DETAILS`に書かれている。
--
-- 一覧に出ないユーザIDの優先順位とSSHの公開鍵は、別のgpgの呼び出しで引く。
-- 引き方は`Lookup`として受け取るので、テストではgpgを呼ばずに済ませられる。
module GpgEarendel.Listing
  ( Lookup (..)
  , UserIdDetails (..)
  , ListingError (..)
  , parseCertificates
  , parseUserIdDetails
  , signatureClassField
  , userIdFlagsField
  ) where

import Data.Char (isAlphaNum)
import Data.List (sortOn)
import GpgEarendel.Certificate
import GpgEarendel.Colon
import GpgEarendel.Named
import GpgEarendel.Parser
import GpgEarendel.Preference
import GpgEarendel.Time
import Himari hiding (try, (<?>))
import Text.Megaparsec hiding (many, some, try)
import Text.Megaparsec.Char
import Text.Megaparsec.Char.Lexer qualified as L

-- | 一覧に出ない情報の引き方。
data Lookup m = Lookup
  { userIdDetails :: Text -> m [UserIdDetails]
  -- ^ 主鍵のフィンガープリントから、ユーザIDごとの情報を一覧と同じ順に引く。
  , sshKey :: Text -> m Text
  -- ^ 鍵のフィンガープリントから、OpenSSHの形式の公開鍵を引く。
  }

-- | `--edit-key`の出力から読む、ユーザIDごとの情報。
data UserIdDetails = UserIdDetails
  { userId :: Text
  , primary :: Bool
  , preferences :: Preferences
  }
  deriving stock (Eq, Show)

data ListingError
  = -- | その位置に来るはずの無い行。
    UnexpectedRecord Record
  | -- | 鍵の行の後ろに続くはずの`fpr`や`grp`の行が無い。
    MissingRecord Text Record
  | -- | 失効の署名ではないのに、失効の理由の説明文がある。
    UnexpectedComment Record
  | -- | 一覧と`--edit-key`でユーザIDが食い違う。
    UserIdMismatch Text [Text] [Text]
  deriving stock (Eq, Show)

instance Exception ListingError where
  displayException = \case
    UnexpectedRecord record -> "gpgの出力に予期しない行があります: " <> show record
    MissingRecord kind record -> show kind <> "の行が続いていません: " <> show record
    UnexpectedComment record -> "失効の署名ではないのに説明文があります: " <> show record
    UserIdMismatch fingerprint listed edited ->
      convert fingerprint
        <> "のユーザIDが一覧と--edit-keyで食い違っています: "
        <> show listed
        <> " "
        <> show edited

-- | 一覧の出力の行から証明書を組み立てる。
parseCertificates :: (MonadThrow m) => Lookup m -> [Record] -> m [Certificate]
parseCertificates lookup' = \case
  [] -> pure []
  record : rest
    -- 信用データベースの情報で、一時的な鍵束では意味を持たない。
    | record.kind == "tru" -> parseCertificates lookup' rest
    | record.kind == "pub" -> do
        let (body, next) = break (\r -> r.kind == "pub") rest
        (:) <$> certificate lookup' record body <*> parseCertificates lookup' next
    | otherwise -> throwM (UnexpectedRecord record)

certificate :: (MonadThrow m) => Lookup m -> Record -> [Record] -> m Certificate
certificate lookup' header body = do
  (primaryKey, rest) <- key lookup' Nothing header body
  sections <- splitSections rest
  listedUserIds <- traverse (uncurry userId) [(r, sigs) | (r, sigs) <- sections, r.kind == "uid"]
  details <- lookup'.userIdDetails primaryKey.fingerprint
  let listedNames = fmap fst listedUserIds
      detailNames = fmap (.userId) details
  unless (listedNames == detailNames) do
    throwM (UserIdMismatch primaryKey.fingerprint listedNames detailNames)
  let userIds = zipWith snd listedUserIds details
  subkeys <- for [(r, sigs) | (r, sigs) <- sections, r.kind == "sub"] \(r, sigs) -> do
    (subkey, remaining) <- key lookup' primaryKey.expires r sigs
    unless (null remaining) do
      throwM (UnexpectedRecord (fromMaybe r (headMay remaining)))
    pure subkey
  pure Certificate{primaryKey, userIds, subkeys}

-- | 主鍵の後ろを、`uid`か`sub`の行で始まる区切りに分ける。
--
-- 写真のユーザIDの`uat`は今は使っていないので、読まずに失敗にする。
splitSections :: (MonadThrow m) => [Record] -> m [(Record, [Record])]
splitSections = \case
  [] -> pure []
  record : rest
    | record.kind `elem` ["uid", "sub"] -> do
        let (body, next) = break isSectionStart rest
        ((record, body) :) <$> splitSections next
    | otherwise -> throwM (UnexpectedRecord record)

-- | 主鍵の後ろで新しい区切りを始める行かどうか。
--
-- 読まない`uat`も、前の区切りに混ぜずにそこで区切って失敗にする。
isSectionStart :: Record -> Bool
isSectionStart record = record.kind `elem` ["uid", "sub", "uat"]

-- | 鍵の行と、それに続く`fpr`、`grp`、`pkd`、署名の行を読む。
--
-- 2番目の引数は、副鍵を読む時の主鍵の有効期限。
-- 主鍵が期限切れになると副鍵も使えなくなるので、`authorizedKey`の期限に合わせる。
-- 主鍵を読む時は`Nothing`を渡す。
--
-- 残りの行を返す。
key
  :: (MonadThrow m) => Lookup m -> Maybe Time -> Record -> [Record] -> m (PublicKey, [Record])
key lookup' primaryExpires header = \case
  fpr : grp : more
    | fpr.kind == "fpr" && grp.kind == "grp" -> do
        let (pkds, afterData) = span (\r -> r.kind == "pkd") more
            (sigs, remaining) = span isSignature afterData
        fingerprint <- parseField hexText 10 fpr
        keygrip <- parseField hexText 10 grp
        revoked <- parseField revokedField 2 header
        keyLength <- parseField L.decimal 3 header
        algorithm <- publicKeyAlgorithm <$> parseField L.decimal 4 header
        keyId <- parseField hexText 5 header
        created <- parseField timeField 6 header
        expires <- parseField (optional timeField) 7 header
        capabilities <- parseField capabilitiesField 12 header
        curve <- parseField (optional curveField) 17 header
        -- 失効した鍵は、SSHの公開鍵を書き出さない。
        -- SSHはOpenPGPの失効を知らないので、
        -- 書き出すと使う側が`revoked`を見落とした時にその鍵でログインできてしまう。
        -- 失効は公開鍵の中身で決まるので、同じ公開鍵からは同じ結果になる。
        -- 期限切れは読む時刻で変わるので、ここでは見ずに`expires`を使う側に任せる。
        ssh <-
          if capabilities.authenticate && not revoked
            then Just <$> lookup'.sshKey fingerprint
            else pure Nothing
        let authorizedKey = authorizedKeyLine (catMaybes [expires, primaryExpires]) <$> ssh
        keyData <- traverse keyDatum pkds
        signatures <- traverse signature sigs
        pure
          ( PublicKey
              { fingerprint
              , keyId
              , keygrip
              , revoked
              , algorithm
              , curve
              , length = keyLength
              , created
              , expires
              , capabilities
              , ssh
              , authorizedKey
              , keyData
              , signatures
              }
          , remaining
          )
  -- 取り消し人を指定した鍵の`rvk`の行のように、読まない種類の行が挟まった時は、
  -- 行が足りないのではなく、その行を読めないことを原因として報告する。
  -- 後ろに続くはずの種類の行が来た時や、行が尽きた時は、行が足りないものとして報告する。
  fpr : rest | fpr.kind == "fpr" -> case rest of
    other : _ | not (afterGrp other) -> throwM (UnexpectedRecord other)
    _ -> throwM (MissingRecord "grp" header)
  other : _ | not (afterFpr other) -> throwM (UnexpectedRecord other)
  _ -> throwM (MissingRecord "fpr" header)
 where
  afterGrp r = r.kind == "pkd" || isSignature r || isSectionStart r
  afterFpr r = r.kind == "grp" || afterGrp r

-- | SSHの公開鍵を、有効期限のうち最も早いものを`expiry-time`に付けた`authorized_keys`の1行にする。
--
-- 期限が1つも無ければ、オプションを付けずにそのまま返す。
authorizedKeyLine :: [Time] -> Text -> Text
authorizedKeyLine expiries ssh = case sortOn (.unix) expiries of
  earliest : _ -> "expiry-time=\"" <> expiryTimeSpec earliest <> "\" " <> ssh
  [] -> ssh

-- | 2番目の欄の有効性のうち、失効しているかどうか。
--
-- 期限切れのような他の状態は、実行した時刻や鍵束の信用度で変わるので読まない。
revokedField :: Parser Bool
revokedField =
  (== 'r') <$> oneOf ['o', 'i', 'd', 'r', 'e', '-', 'q', 'n', 'm', 'f', 'u', 'w', 's'] <?> "有効性"

-- | `--fixed-list-mode`でUNIX時刻になっている日時の欄。
timeField :: Parser Time
timeField = fromUnix <$> L.decimal

-- | 17番目の欄の楕円曲線の名前。
curveField :: Parser Text
curveField = takeWhile1P (Just "曲線の名前") isAlphaNum

-- | 12番目の欄の能力。
--
-- 小文字が鍵そのものの能力である。
-- 主鍵の行の大文字は副鍵も含めた鍵全体で使える能力で、時刻によって変わるので読まない。
capabilitiesField :: Parser Capabilities
capabilitiesField = foldl' (&) incapable <$> many capability
 where
  incapable = Capabilities{certify = False, sign = False, encrypt = False, authenticate = False}
  capability =
    choice
      [ (\c -> c{certify = True}) <$ char 'c'
      , (\c -> c{sign = True}) <$ char 's'
      , (\c -> c{encrypt = True}) <$ char 'e'
      , (\c -> c{authenticate = True}) <$ char 'a'
      , id <$ oneOf ['A' .. 'Z']
      ]
      <?> "能力"

keyDatum :: (MonadThrow m) => Record -> m KeyDatum
keyDatum record = do
  position <- parseField L.decimal 2 record
  bits <- parseField L.decimal 3 record
  value <- parseField hexText 4 record
  pure KeyDatum{index = position, bits, value}

-- | `uid`の行と、それに続く署名の行を読む。
--
-- ユーザIDの文字列と、`--edit-key`の情報を受け取ってユーザIDを作る関数を返す。
-- 一覧と`--edit-key`のユーザIDが同じ並びかを、文字列で確かめてから組み合わせるためである。
userId :: (MonadThrow m) => Record -> [Record] -> m (Text, UserIdDetails -> UserId)
userId record sigs = do
  revoked <- parseField revokedField 2 record
  created <- parseField (optional timeField) 6 record
  expires <- parseField (optional timeField) 7 record
  userIdHash <- parseField hexText 8 record
  name <- parseField escapedText 10 record
  signatures <- for sigs \r -> if isSignature r then signature r else throwM (UnexpectedRecord r)
  pure
    ( name
    , \details ->
        UserId
          { userId = name
          , hash = userIdHash
          , primary = details.primary
          , revoked
          , created
          , expires
          , preferences = details.preferences
          , signatures
          }
    )

isSignature :: Record -> Bool
isSignature record = record.kind `elem` ["sig", "rev"]

-- | `sig`か`rev`の行。
signature :: (MonadThrow m) => Record -> m Signature
signature record = do
  check <- parseField checkField 2 record
  algorithm <- publicKeyAlgorithm <$> parseField L.decimal 4 record
  issuerKeyId <- parseField hexText 5 record
  created <- parseField timeField 6 record
  expires <- parseField (optional timeField) 7 record
  -- 署名した鍵が無い時は空で、検証に失敗した時は`[Bad signature] `のようなエラーの文が入る。
  -- どちらもユーザIDではないので読まない。
  issuerUserId <-
    if check `elem` [MissingKey, CheckError]
      then pure Nothing
      else Just <$> parseField escapedText 10 record
  (classId, exportable, reasonCode) <- parseField signatureClassField 11 record
  issuerFingerprint <- parseField (optional hexText) 13 record
  hashAlgorithm' <- hashAlgorithm <$> parseField L.decimal 16 record
  comment <- parseField (optional (notFollowedBy eof *> escapedText)) 21 record
  revocationReason' <- case (reasonCode, comment) of
    (Just code, _) -> pure (Just RevocationReason{code = revocationReason code, comment})
    (Nothing, Nothing) -> pure Nothing
    (Nothing, Just _) -> throwM (UnexpectedComment record)
  pure
    Signature
      { signatureClass = signatureClass classId
      , exportable
      , check
      , algorithm
      , hashAlgorithm = hashAlgorithm'
      , issuerKeyId
      , issuerFingerprint
      , issuerUserId
      , created
      , expires
      , revocationReason = revocationReason'
      }

-- | 署名の行の2番目の欄の、検証の結果。
checkField :: Parser SignatureCheck
checkField =
  choice [Good <$ char '!', Bad <$ char '-', MissingKey <$ char '?', CheckError <$ char '%']
    <?> "検証の結果"

-- | 11番目の欄の署名の種類。
--
-- `13x`のように、16進数2桁の種類の後ろに、
-- 書き出せる署名なら`x`、鍵束の中だけの署名なら`l`が続く。
-- 失効の署名では`28x,03`のように、カンマの後ろに16進数2桁の理由が続く。
signatureClassField :: Parser (Int, Bool, Maybe Int)
signatureClassField = do
  classId <- hexByte
  exportable <- (True <$ char 'x') <|> (False <$ char 'l') <?> "書き出せるかの印"
  reason <- optional (char ',' *> hexByte)
  pure (classId, exportable, reason)

-- | `--edit-key`の出力から、ユーザIDごとの情報を読む。
--
-- `uid`の行の13番目の欄が優先順位、14番目の欄が`1,p`のような番号と印である。
parseUserIdDetails :: (MonadThrow m) => Text -> m [UserIdDetails]
parseUserIdDetails output = do
  records <- parseRecords output
  for [r | r <- records, r.kind == "uid"] \record -> do
    name <- parseField escapedText 10 record
    preferences <- parseField preferencesField 13 record
    primary <- parseField userIdFlagsField 14 record
    pure UserIdDetails{userId = name, primary, preferences}

-- | `--edit-key`の`uid`の行の14番目の欄のうち、主のユーザIDかどうか。
--
-- 番号とカンマの後ろに、gpgの`show_key_with_all_names_colon`が印の文字を並べる。
-- `p`が主、`r`が失効、`e`が期限切れ、`s`が選択中、`m`が印を付けたユーザIDを表す。
userIdFlagsField :: Parser Bool
userIdFlagsField = do
  void (L.decimal :: Parser Int)
  void (char ',')
  flags <- many (oneOf ['p', 'r', 'e', 's', 'm'] <?> "ユーザIDの印")
  pure ('p' `elem` flags)
