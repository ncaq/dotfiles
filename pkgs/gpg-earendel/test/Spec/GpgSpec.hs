-- | 実際のgpgで作った鍵を、実際のgpgで読むテスト。
--
-- 鍵は`Fixture.generateKeyring`がテストのたびに作る。
-- 作るのに数秒かかるので、作って読むのは一度だけにして、各テストで共有する。
module Spec.GpgSpec (tests) where

import Data.List qualified as L
import Data.Text qualified as T
import Fixture
import GpgEarendel.Certificate
import GpgEarendel.Gpg
import GpgEarendel.Named
import GpgEarendel.Preference
import GpgEarendel.Time
import Himari
import Test.Sandwich

data Loaded = Loaded
  { generated :: Generated
  , keyring :: Keyring
  , certifiedAlone :: Keyring
  -- ^ 別の主鍵が証明した証明書を、その主鍵の公開鍵無しで読んだもの。
  , certifiedVerified :: Keyring
  -- ^ 同じ証明書を、証明した主鍵の公開鍵で検証して読んだもの。
  }

loaded :: Label "loaded" Loaded
loaded = Label

-- | 1つ目の証明書。
firstCertificate
  :: (HasLabel context "loaded" Loaded, MonadIO m, MonadReader context m) => m Certificate
firstCertificate = do
  Loaded{keyring} <- getContext loaded
  case keyring.certificates of
    certificate : _ -> pure certificate
    [] -> expectationFailure "証明書がありません"

-- | 2つ目の、RSA 4096の証明書。
secondCertificate
  :: (HasLabel context "loaded" Loaded, MonadIO m, MonadReader context m) => m Certificate
secondCertificate = do
  Loaded{keyring} <- getContext loaded
  case keyring.certificates of
    [_, certificate] -> pure certificate
    _ -> expectationFailure "証明書が2つではありません"

-- | 証明書の主鍵と副鍵。
publicKeys :: Certificate -> [PublicKey]
publicKeys certificate = certificate.primaryKey : certificate.subkeys

-- | 証明書の主鍵とユーザIDと副鍵に付いた署名。
certificateSignatures :: Certificate -> [Signature]
certificateSignatures certificate =
  certificate.primaryKey.signatures
    <> concatMap (.signatures) certificate.userIds
    <> concatMap (.signatures) certificate.subkeys

-- | 検証のための公開鍵のファイルを`loadVerifiers`で読んでから、公開鍵のファイルを読む。
readWith :: (MonadUnliftIO m) => [FilePath] -> FilePath -> m Keyring
readWith verifiers path = runSimpleNoLogEnv (loadVerifiers verifiers >>= (`readKeyring` path))

-- | 証明書のユーザIDに付いた、自分以外の主鍵による署名の、検証の結果と発行者。
otherCertifications :: Keyring -> [(SignatureCheck, Maybe Text, Maybe Text)]
otherCertifications keyring =
  [ (s.check, s.issuerFingerprint, s.issuerUserId)
  | c <- keyring.certificates
  , u <- c.userIds
  , s <- u.signatures
  , s.issuerFingerprint /= Just c.primaryKey.fingerprint
  ]

-- | 能力を`csea`の文字で並べる。
letters :: Capabilities -> String
letters c =
  [l | (l, True) <- [('c', c.certify), ('s', c.sign), ('e', c.encrypt), ('a', c.authenticate)]]

tests :: TopSpec
tests = introduceWith "テスト鍵を作って読む" loaded (\action -> withLoaded (void . action)) do
  it "ファイルの中の証明書を順に読む" do
    Loaded{generated, keyring} <- getContext loaded
    fmap (.primaryKey.fingerprint) keyring.certificates
      `shouldBe` [generated.first, generated.second]
  it "副鍵の能力と失効と、失効していない認証の鍵だけのSSHの公開鍵を読む" do
    certificate <- firstCertificate
    fmap (\k -> (letters k.capabilities, k.revoked, isJust k.ssh)) certificate.subkeys
      `shouldBe` [ ("e", False, False)
                 , ("s", False, False)
                 , ("a", False, True)
                 , ("sa", False, True)
                 , ("a", True, False)
                 ]
  it "SSHの公開鍵はOpenSSHの形式で読む" do
    certificate <- firstCertificate
    for_ (mapMaybe (.ssh) certificate.subkeys) \ssh ->
      T.isPrefixOf "ssh-ed25519 " ssh `shouldBe` True
  it "authorized_keysの行は、SSHの公開鍵を持つ鍵だけに作り、末尾をSSHの公開鍵にする" do
    -- 期限の選び方は`Spec.ListingSpec`で確かめる。
    certificate <- firstCertificate
    for_ certificate.subkeys \k ->
      case (k.ssh, k.authorizedKey) of
        (Just ssh, Just line) -> T.isSuffixOf (" " <> ssh) line `shouldBe` True
        (Nothing, Nothing) -> pure ()
        other -> expectationFailure ("SSHの公開鍵と行が食い違っています: " <> show other)
  it "期限切れの副鍵は、失効にせず有効期限を読む" do
    certificate <- firstCertificate
    -- 2番目の副鍵が、固定した過去の時刻に1年の期限で作った署名の副鍵である。
    ((\k -> (k.revoked, k.created.unix, (.unix) <$> k.expires)) <$> certificate.subkeys ^? ix 1)
      `shouldBe` Just (False, 1577836800, Just 1609372800)
  it "失効の理由と、エスケープを戻した説明を読む" do
    certificate <- firstCertificate
    let revocations =
          [r | k <- certificate.subkeys, s <- k.signatures, Just r <- [s.revocationReason]]
    revocations
      `shouldBe` [ RevocationReason
                     { code = revocationReason 3
                     , comment = Just "reason: retired\nsecond line"
                     }
                 ]
  it "ユーザIDのエスケープを戻して、失効を読む" do
    certificate <- firstCertificate
    -- 並び順はgpgが主のユーザIDを先にするので、作った順とは限らない。
    L.sort [(u.userId, u.revoked) | u <- certificate.userIds]
      `shouldBe` [ ("Colon: Name (comment\\with backslash) <colon@example.com>", False)
                 , ("Revoked Uid <revoked@example.com>", True)
                 , ("Test User <test@example.com>", False)
                 ]
  it "主のユーザIDを1つだけ読む" do
    -- 自己署名が同じ時刻なので、どれが主になるかはgpgの選び方による。
    certificate <- firstCertificate
    length [u | u <- certificate.userIds, u.primary, not u.revoked] `shouldBe` 1
  it "失効していないユーザIDの優先順位を読む" do
    certificate <- firstCertificate
    for_ [u | u <- certificate.userIds, not u.revoked] \u ->
      (null u.preferences.symmetric, u.preferences.features.modificationDetection)
        `shouldBe` (False, True)
  it "自分の鍵で作った署名を全て検証できる" do
    Loaded{keyring} <- getContext loaded
    let signatures = concatMap certificateSignatures keyring.certificates
    (null signatures, filter (/= Good) (fmap (.check) signatures)) `shouldBe` (False, [])
  describe "RSA 4096の証明書" do
    it "RSAの鍵は曲線を持たず、有効期限の無い鍵は期限をnullにする" do
      certificate <- secondCertificate
      fmap (\k -> (k.algorithm, k.curve, k.length, isJust k.expires)) (publicKeys certificate)
        `shouldBe` replicate 4 (publicKeyAlgorithm 1, Nothing, 4096, False)
    it "主鍵と副鍵の能力と失効と、認証の鍵だけのSSHの公開鍵を読む" do
      certificate <- secondCertificate
      fmap (\k -> (letters k.capabilities, k.revoked, isJust k.ssh)) (publicKeys certificate)
        `shouldBe` [ ("c", False, False)
                   , ("s", False, False)
                   , ("e", False, False)
                   , ("a", False, True)
                   ]
    it "鍵の素材は、4096ビットの法と、公開指数の65537を読む" do
      certificate <- secondCertificate
      -- 法は最上位のビットが立っているので、16進数でちょうど1024桁になる。
      fmap (\k -> fmap (\d -> (d.index, d.bits, T.length d.value)) k.keyData) (publicKeys certificate)
        `shouldBe` replicate 4 [(0, 4096, 1024), (1, 17, 6)]
      fmap (\k -> (.value) <$> k.keyData ^? ix 1) (publicKeys certificate)
        `shouldBe` replicate 4 (Just "010001")
    it "認証の鍵のSSHの公開鍵はssh-rsaの形式で読み、期限が無いのでそのままauthorized_keysの行にする" do
      certificate <- secondCertificate
      case [(ssh, k.authorizedKey) | k <- certificate.subkeys, Just ssh <- [k.ssh]] of
        [(ssh, line)] -> (T.isPrefixOf "ssh-rsa " ssh, line) `shouldBe` (True, Just ssh)
        other -> expectationFailure ("SSHの公開鍵が1つではありません: " <> show other)
    it "自分の鍵で作った署名はRSAの署名として読む" do
      certificate <- secondCertificate
      let signatures = certificateSignatures certificate
      (null signatures, L.nub (fmap (.algorithm) signatures))
        `shouldBe` (False, [publicKeyAlgorithm 1])
  it "別の主鍵の証明は、その主鍵の公開鍵が無ければ発行者の名前無しのmissingKeyとして読む" do
    Loaded{generated, certifiedAlone} <- getContext loaded
    fmap (.primaryKey.fingerprint) certifiedAlone.certificates `shouldBe` [generated.certified]
    otherCertifications certifiedAlone `shouldBe` [(MissingKey, Just generated.first, Nothing)]
  it "検証のためのファイルを渡すと、別の主鍵の証明を検証し、その主鍵の証明書は書き出さない" do
    Loaded{generated, certifiedVerified} <- getContext loaded
    fmap (.primaryKey.fingerprint) certifiedVerified.certificates
      `shouldBe` [generated.certified]
    -- 発行者の名前はgpgが選んだ主のユーザIDになるので、どちらになるかは決まらない。
    let firstUserIds =
          [ "Test User <test@example.com>"
          , "Colon: Name (comment\\with backslash) <colon@example.com>"
          ]
    fmap (over _3 (fmap (`elem` firstUserIds))) (otherCertifications certifiedVerified)
      `shouldBe` [(Good, Just generated.first, Just True)]
  it "ユーザIDが無く鍵束に取り込まれない証明書は、読む対象にしない" do
    Loaded{generated} <- getContext loaded
    keyring <- readWith [] generated.uidlessFile
    keyring.certificates `shouldBe` []
  it "主鍵に見せかけた検証のための証明書の副鍵があっても、検証のための証明書は書き出さない" do
    Loaded{generated} <- getContext loaded
    keyring <- readWith [generated.file] generated.disguisedFile
    fmap (.primaryKey.fingerprint) keyring.certificates `shouldBe` [generated.certified]
  it "検証のためのファイルにある読む対象の失効証明書は、読む対象に合わせずに止める" do
    -- `loadVerifiers`が空の鍵束へ取り込むと、合わさる先の無い失効証明書でgpgが失敗する。
    Loaded{generated} <- getContext loaded
    result <- try (readWith [generated.revokingFile] generated.certifiedFile)
    over _Left (\case GpgFailed args _ _ -> Just args; _ -> Nothing) (void result)
      `shouldBe` Left (Just ["--import", generated.revokingFile])
  it "読む対象の主鍵と同じ鍵を副鍵に持つ検証のための証明書は書き出さない" do
    Loaded{generated} <- getContext loaded
    -- 前提として、検証のための証明書の副鍵が読む対象の主鍵と同じフィンガープリントになっている。
    shadowing <- readWith [] generated.shadowingFile
    [k.fingerprint | c <- shadowing.certificates, k <- c.subkeys] `shouldBe` [generated.shadowed]
    keyring <- readWith [generated.shadowingFile] generated.shadowedFile
    fmap (.primaryKey.fingerprint) keyring.certificates `shouldBe` [generated.shadowed]
  it "検証のためのファイルに読む対象と同じ証明書があれば止める" do
    Loaded{generated} <- getContext loaded
    result <- try (readWith [generated.file] generated.file)
    over
      _Left
      (\case VerifierOverlaps fingerprints -> Just fingerprints; _ -> Nothing)
      result
      `shouldBe` Left (Just [generated.first, generated.second])
  it "鍵ではないファイルはgpgの失敗として伝える" do
    Loaded{generated} <- getContext loaded
    let notKey = takeDirectory generated.file </> "not-a-key.txt"
    writeBinaryFile notKey "not a key\n"
    result <- try (readWith [] notKey)
    over _Left (\case GpgFailed args _ _ -> Just args; _ -> Nothing) result
      `shouldBe` Left (Just ["--import", notKey])
 where
  withLoaded :: (MonadThrow m, MonadUnliftIO m) => (Loaded -> m ()) -> m ()
  withLoaded action = withSystemTempDirectory "gpg-earendel-test" \home -> do
    generated <- generateKeyring home
    keyring <- readWith [] generated.file
    certifiedAlone <- readWith [] generated.certifiedFile
    certifiedVerified <- readWith [generated.file] generated.certifiedFile
    action Loaded{generated, keyring, certifiedAlone, certifiedVerified}
