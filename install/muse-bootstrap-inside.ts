/**
 * `muse.ts`がbubblewrapの中で走らせる、Nixのブートストラップの処理。
 *
 * ここでは`/nix`はtmpfsの上の公式のNixのストアです。
 * 公式のNixでパッチを当てたNixを取ってきて、
 * パッチを当てたNixでホームディレクトリ配下のストアへコピーします。
 *
 * 引数は以下の順です。
 *
 * - 公式のNixのtarballを展開したディレクトリ
 * - ホームディレクトリ配下のストアの親。ストアの実体は`<この値>/nix/store`
 * - 取ってきたNixを置くGCのルートのパス
 */

import { constants } from "node:fs";
import { access, mkdir, open, readdir, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { capture, isErrnoException, pathExists, replaceSymbolicLink, run } from "./process.ts";

const [tarballDir, storeParent, bootstrapNix] = process.argv.slice(2);
if (tarballDir == null || storeParent == null || bootstrapNix == null) {
  throw new Error(
    "使い方: muse-bootstrap-inside.ts <tarballを展開したディレクトリ> <ストアの親> <GCのルート>",
  );
}

/**
 * tarballのストアには、Nixのコンポーネントのライブラリなども入っています。
 * 実行ファイルの`nix`を持つ`nix-<版>`だけを選びます。
 */
async function findOfficialNix(): Promise<string> {
  const candidates = (await readdir("/nix/store"))
    .filter((name) => /^[0-9a-z]{32}-nix-[0-9]/.test(name))
    .map((name) => join("/nix/store", name));
  const executables = await Promise.all(
    candidates.map(async (candidate) => {
      try {
        await access(join(candidate, "bin/nix"), constants.X_OK);
        return candidate;
      } catch (error) {
        // 実行ファイルが無いか実行できないものは候補から外します。
        // それ以外の失敗は想定していないので投げ直します。
        if (isErrnoException(error) && (error.code === "ENOENT" || error.code === "EACCES")) {
          return undefined;
        }
        throw error;
      }
    }),
  );
  const found = executables.find((executable) => executable != null);
  if (found == null) {
    throw new Error("公式のNixのtarballに nix の実行ファイルが見つかりません");
  }
  return found;
}

/**
 * tarballのストアのパスをデータベースへ登録します。
 * 前の実行が途中で失敗して作業ディレクトリが残っていれば、登録は済んでいます。
 * データベースは登録の途中でも作られるので、登録を終えた時に置く印で見分けます。
 */
async function loadDatabase(officialNix: string, extractedTarball: string): Promise<void> {
  const loaded = "/nix/var/nix/dotfiles-bootstrap-db-loaded";
  if (await pathExists(loaded)) {
    return;
  }
  const reginfo = await open(join(extractedTarball, ".reginfo"));
  try {
    await run(join(officialNix, "bin/nix-store"), ["--load-db"], {
      stdio: [reginfo.fd, "inherit", "inherit"],
    });
  } finally {
    await reginfo.close();
  }
  await writeFile(loaded, "");
}

const officialNix = await findOfficialNix();
await loadDatabase(officialNix, tarballDir);

// パッチを当てたNixは普段はCIがビルドしてキャッシュへ載せたものを取ってきます。
// 載る前に実行してもここでビルドできるように、ビルドは禁止しません。
// マニュアルの出力は要らないので、実行ファイルのある出力だけを取ります。
const patchedNix = (
  await capture(join(officialNix, "bin/nix"), [
    "build",
    "--no-link",
    "--print-out-paths",
    "--accept-flake-config",
    ".#nix-xattr-retry^out",
  ])
).trim();

// ここから先はパッチを当てたNixで、ホームディレクトリ配下のストアへ書きます。
// 論理的なストアの場所は`/nix/store`のまま、実体を`<ストアの親>/nix/store`に置きます。
// 署名はキャッシュから取ってくる時に確かめているので、コピーでは確かめ直しません。
await run(join(patchedNix, "bin/nix"), [
  "copy",
  "--no-check-sigs",
  "--to",
  `local?root=${storeParent}`,
  patchedNix,
]);

// 適用までの間に使うNixをGCで消されないように、GCのルートに置きます。
// 完了の印も兼ねるので、コピーが終わってから置きます。
await mkdir(dirname(bootstrapNix), { recursive: true });
await replaceSymbolicLink(patchedNix, bootstrapNix);
