-- | keys.openpgp.orgへの公開鍵の送信。
--
-- 使うのはVKSのAPIで、仕様は<https://keys.openpgp.org/about/api>に書かれている。
-- `gpg --send-keys`は鍵束にある鍵しか送れないので、公開鍵のファイルをHTTPで直接送る。
--
-- 送ったものは載っているものに合わさるので、何度送っても同じ結果になる。
-- 送る前に載っているものと比べるのは、`--dry-run`で送る必要があるかを見せるためである。
--
-- サーバは送ったものをそのまま返さず、以下を除いて返す。
--
-- - 他の鍵による証明。比べる時に公開鍵のファイルの側からも除くので、違いとして数えない
-- - 確認の済んでいないメールアドレスのユーザID。
--   新しく足したユーザIDと見分けられないので除かずに比べ、確認が済むまで毎回送り直す。
--   送るたびに確認が済んでいないことを知らせるので、気付かないまま放っておくことにはならない
module GpgEarendel.Publish.KeysOpenpgpOrg
  ( Uploaded (..)
  , publishToKeysOpenpgpOrg
  ) where

import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Gpg (GpgError (..), ownNoveltiesOver)
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import GpgEarendel.Status (Novelty, noveltyName)
import Himari
import Network.HTTP.Simple qualified as Http

-- | `POST /vks/v1/upload`の本文。
newtype Upload = Upload
  { keytext :: Text
  -- ^ ASCII armorの公開鍵。
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Upload

-- | `POST /vks/v1/upload`の応答のうち、使うものだけを読む。
data Uploaded = Uploaded
  { keyFpr :: Text
  -- ^ サーバが受け取った主鍵のフィンガープリント。
  , status :: Map Text Text
  -- ^ メールアドレスごとの状態。`published`なら、そのアドレスで引ける。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[FieldLabelModifier '[CamelToSnake]] Uploaded

-- | 公開鍵のファイルをkeys.openpgp.orgへ送る。
publishToKeysOpenpgpOrg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => String -> Bool -> Target -> m Outcome
publishToKeysOpenpgpOrg base dryRun target = do
  current <- fetch base target.fingerprint
  -- 載っていなければ証明書ごと無いので、比べるまでもなく送る。
  missing <- join <$> for current (compareWith target.path)
  if
    | missing == Just [] -> pure AlreadyCurrent
    | dryRun -> pure WouldUpdate
    | otherwise -> do
        for_ missing \novelties ->
          logInfoN
            ("keys.openpgp.orgに無いもの: " <> convert (unwords (fmap noveltyName novelties)))
        uploaded <- upload base target
        let unpublished = Map.keys (Map.filter (/= "published") uploaded.status)
        unless (null unpublished) do
          logWarnN
            ( "keys.openpgp.orgで確認されていないメールアドレスがあります。"
                <> "https://keys.openpgp.org/upload から公開鍵を送って確認のメールを受け取るまで、"
                <> "これらのアドレスでは引けません: "
                <> T.unwords unpublished
            )
        pure Updated

-- | 公開鍵のファイルにあって、サーバが返した公開鍵には無いものの種類。比べられなければ`Nothing`。
--
-- 他の鍵による証明は、サーバが除いて返すので数えない。
--
-- 確認の済んだメールアドレスが1つも無いと、サーバはユーザIDの無い公開鍵を返す。
-- gpgはそれを取り込めないので、比べられないものとして送る側に倒す。
compareWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => FilePath -> ByteString -> m (Maybe [Novelty])
compareWith path served =
  try (ownNoveltiesOver served path) >>= \case
    Right missing -> pure (Just missing)
    Left (GpgFailed{}) -> pure Nothing
    Left failure -> throwM failure

-- | 主鍵のフィンガープリントで、載っている公開鍵を引く。載っていなければ`Nothing`。
fetch :: (MonadIO m, MonadThrow m) => String -> Text -> m (Maybe ByteString)
fetch base fingerprint = do
  -- フィンガープリントは大文字で、`0x`を付けない決まりになっている。
  let url = base <> "/vks/v1/by-fingerprint/" <> convert (T.toUpper fingerprint)
  response <- Http.parseRequest url >>= Http.httpBS . agent
  case Http.getResponseStatusCode response of
    200 -> pure (Just (Http.getResponseBody response))
    404 -> pure Nothing
    code -> throwM (ServerRefused url code (TE.decodeUtf8Lenient (Http.getResponseBody response)))

-- | 公開鍵のファイルを送る。
upload :: (MonadIO m, MonadThrow m) => String -> Target -> m Uploaded
upload base target = do
  let url = base <> "/vks/v1/upload"
  -- 本文のJSONに文字列として入れるので、ASCII armorのものだけを送る。
  keytext <-
    liftIO (B.readFile target.path)
      >>= either (const (throwM (NotArmored target.path))) pure . TE.decodeUtf8'
  unless ("-----BEGIN PGP PUBLIC KEY BLOCK-----" `T.isPrefixOf` T.stripStart keytext) do
    throwM (NotArmored target.path)
  request <- Http.parseRequest ("POST " <> url)
  response <- Http.httpLBS (Http.setRequestBodyJSON Upload{keytext} (agent request))
  let body = Http.getResponseBody response
      code = Http.getResponseStatusCode response
  unless (code == 200) do
    throwM (ServerRefused url code (TE.decodeUtf8Lenient (BL.toStrict body)))
  uploaded <- either (throwM . InvalidServerResponse url) pure (eitherDecode @Uploaded body)
  unless (T.toUpper uploaded.keyFpr == T.toUpper target.fingerprint) do
    throwM (FingerprintMismatch target.fingerprint uploaded.keyFpr)
  pure uploaded

-- | 何が要求しているのかをサーバの側で見分けられるようにする。
agent :: Http.Request -> Http.Request
agent = Http.setRequestHeader "User-Agent" ["gpg-earendel"]
