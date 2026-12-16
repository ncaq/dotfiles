/**
 * MuseのVMでNixを用意して、このdotfilesの設定を適用します。
 * `install.sh`がMuseのVMだと判定した時に、Nixの用意から先をここへ任せます。
 * MuseのVMには必ずNode.js 24以上が入っているので、
 * ビルドせずに`node`で型を取り除いてそのまま実行します。
 *
 * ストアの実体は永続するホームディレクトリ配下の`~/nix`に置いて、
 * `/nix`をそこへのシンボリックリンクにします。
 * 永続するのはホームディレクトリだけで、
 * ストアの場所そのものを変えるとbinary cacheが使えなくなるからです。
 * ルートのoverlayへの変更はVMの置き換えで消えるので、
 * `/nix`のシンボリックリンクは毎回確かめて張り直します。
 * 経緯は https://github.com/ncaq/dotfiles/issues/2030 に書いています。
 */

import { createHash } from "node:crypto";
import { constants, createReadStream, type Stats } from "node:fs";
import {
  access,
  chmod,
  chown,
  lstat,
  mkdir,
  readdir,
  readlink,
  rename,
  rm,
  stat,
  symlink,
} from "node:fs/promises";
import { dirname, join } from "node:path";
import { pipeline } from "node:stream/promises";
import {
  CommandFailure,
  isErrnoException,
  isSymbolicLink,
  pathExists,
  replaceSymbolicLink,
  run,
} from "./process.ts";

/**
 * MuseのVMのNixの設定です。
 * 適用した後は`home/core/nix-daemon.nix`と`home/muse/nix-daemon.nix`が、
 * ホームディレクトリの`nix.conf`に同じものを書きますが、
 * 最初の適用までの間はここで渡します。
 * `extra-experimental-features`は全ての環境で要るので`home/core/nix-daemon.nix`に、
 * それ以外はMuseのVMのためのものなので`home/muse/nix-daemon.nix`に、
 * 値の理由と一緒に書いています。
 */
const museNixConfig = [
  "extra-experimental-features = nix-command flakes",
  "allow-symlinked-store = true",
  "build-users-group =",
  "require-drop-supplementary-groups = false",
  "always-allow-substitutes = true",
  "extra-ignored-acls = user.hatch_tainted user.hatch_tainted.n user.hatch_tainted.u",
].join("\n");

/**
 * ブートストラップに使う公式のNixの版。
 * 取ってくるのはパッチを当てたNixだけで、flakeを評価できれば版は問いません。
 * tarballのURLは版を含むので固定しています。
 * このflakeを評価できなくなったら上げます。
 * 上げる時は`officialNixSha256`も更新します。
 */
const officialNixVersion = "2.36.1";
/**
 * 公式のNixのtarballの名前。展開したディレクトリの名前も同じです。
 */
const officialNixName = `nix-${officialNixVersion}-x86_64-linux`;
/**
 * 公式のNixのtarballのSHA-256。
 * 配布物には署名が無いので、取ってきたものをこの値で照合します。
 * 配布元の`<tarball>.sha256`の値と、取ってきたものを手元で計算した値が一致することを確かめて書いています。
 */
const officialNixSha256 = "f2e2db957cdd61d1553e1080e984044413cf46c714ce06ba2e2cc9b84297e678";

function homeDirectory(): string {
  const value = process.env["HOME"];
  if (value == null || value === "") {
    throw new Error("HOME が設定されていません");
  }
  return value;
}

/**
 * このdotfilesのリポジトリ。
 * このファイルは`<リポジトリ>/pkgs/dotfiles-install-muse/src`にあります。
 * どこから実行されても同じリポジトリを使うように、
 * カレントディレクトリではなくこのファイルの場所から求めます。
 * ブートストラップと適用は、どちらもここをflakeとして読みます。
 */
const repository = join(import.meta.dirname, "../../..");
const home = homeDirectory();
const nixRoot = join(home, "nix");
/**
 * ブートストラップで取ってきたパッチを当てたNixのGCのルート。
 * 最初の適用までの間だけ置いて、適用でプロファイルにNixが入ったら消します。
 * 残すと、プロファイルのNixが新しくなっても古いNixがGCで消えないためです。
 * 中身は`/nix/store`を指すので、`/nix`を張るまでは辿れません。
 */
const bootstrapNix = join(nixRoot, "var/nix/gcroots/dotfiles-bootstrap-nix");
/**
 * 適用した後にプロファイルに入る、パッチを当てたNix。
 * `/nix`を辿るので、`/nix`を張ってから確かめます。
 */
const profileNix = join(home, ".nix-profile/bin/nix");

/**
 * プロファイルのNixを実行できるか。
 * プロファイルはシンボリックリンクを重ねたものなので、
 * 末端のストアのパスまで辿れて実行できることを確かめます。
 */
async function hasProfileNix(): Promise<boolean> {
  try {
    await access(profileNix, constants.X_OK);
    return true;
  } catch (error) {
    // 辿れないか実行できなければ、プロファイルにNixは無いものとします。
    // それ以外の失敗は想定していないので投げ直します。
    if (isErrnoException(error) && (error.code === "ENOENT" || error.code === "EACCES")) {
      return false;
    }
    throw error;
  }
}

/**
 * ストアの実体を置くディレクトリを用意します。
 *
 * ホームディレクトリはsetgidでグループがnogroupになっていて、
 * 配下に作られる読み取り専用のディレクトリを、
 * Nixがストアへ足す時のように別の親へrenameできません。
 * ストアの根をグループrootかつsetgidにしておくと、
 * 配下もグループrootになってrenameが通ります。
 */
async function prepareNixRoot(): Promise<void> {
  if (await pathExists(nixRoot)) {
    return;
  }
  await mkdir(nixRoot);
  // 所有者は変えずに、グループだけをrootにします。
  await chown(nixRoot, -1, 0);
  await chmod(nixRoot, (await stat(nixRoot)).mode | 0o2000);
}

/**
 * 書き込みを禁止したディレクトリを含む、展開したストアを消します。
 */
async function removeTree(path: string): Promise<void> {
  if (!(await pathExists(path))) {
    return;
  }
  await run("chmod", ["-R", "u+w", path]);
  await rm(path, { recursive: true, force: true });
}

/**
 * 作業ディレクトリを使い回してはいけない理由。使い回してよければ`undefined`。
 */
function unsafeReason(status: Stats): string | undefined {
  if (status.isSymbolicLink()) {
    return "シンボリックリンクです";
  }
  if (!status.isDirectory()) {
    return "ディレクトリではありません";
  }
  if (status.uid !== process.getuid?.()) {
    return `所有者がuid ${status.uid}です`;
  }
  if ((status.mode & 0o077) !== 0) {
    return `権限が${(status.mode & 0o777).toString(8)}です`;
  }
  return undefined;
}

/**
 * ブートストラップの作業ディレクトリを、自分だけが書ける状態で用意します。
 *
 * 作業ディレクトリは誰でも書ける`/var/tmp`の決まった名前の場所に置き、
 * 再実行した時に中身を使い回します。
 * 他のuidのプロセスが先に作って中身を置いていると、
 * それをbubblewrapの中でrootとして実行してしまうので、
 * 自分が持ち、自分しか書けないディレクトリでなければ使いません。
 * その時は消さずにエラーで止めます。
 * 他のuidが作ったものをrootで再帰的に消すと、
 * 消している途中で中をシンボリックリンクに差し替えられた時に、
 * リンク先を消してしまう恐れがあるからです。
 */
async function prepareWorkDirectory(work: string): Promise<void> {
  const status = await lstat(work).catch((error: unknown) => {
    if (isErrnoException(error) && error.code === "ENOENT") {
      return undefined;
    }
    throw error;
  });
  if (status != null) {
    const reason = unsafeReason(status);
    if (reason == null) {
      return;
    }
    throw new Error(
      `${work} は${reason}。自分が作ったものではない恐れがあるので使いません。中身を確かめてから消して、install.sh を再実行してください`,
    );
  }
  await mkdir(work, { mode: 0o700 });
}

/**
 * 公式のNixのtarballを展開します。
 * 展開したストアを`<作業ディレクトリ>/nix/store`へ移し終えたことを、展開を終えた印にします。
 * 途中で切れていたら、展開しかけたものを消してやり直します。
 */
async function extractOfficialNix(
  work: string,
  extract: string,
  tarballDir: string,
): Promise<void> {
  const store = join(work, "nix/store");
  if (await pathExists(store)) {
    return;
  }
  await removeTree(extract);
  await mkdir(extract, { recursive: true });
  await mkdir(join(work, "nix"), { recursive: true });
  // 照合する前の中身を展開しないように、一度ファイルに書いてから照合します。
  const tarball = join(work, `${officialNixName}.tar.xz`);
  // READMEの推奨の形に加えて、リダイレクト先も含めてHTTPS以外の通信を禁止します。
  await run("curl", [
    "--fail",
    "--silent",
    "--show-error",
    "--location",
    "--proto",
    "=https",
    "--output",
    tarball,
    `https://releases.nixos.org/nix/nix-${officialNixVersion}/${officialNixName}.tar.xz`,
  ]);
  const hash = createHash("sha256");
  await pipeline(createReadStream(tarball), hash);
  const actual = hash.digest("hex");
  if (actual !== officialNixSha256) {
    // 壊れたものや差し替えられたものを使い回さないように消します。
    await rm(tarball, { force: true });
    throw new Error(
      `公式のNixのtarballのSHA-256が一致しません。期待した値は ${officialNixSha256} で、取ってきたものは ${actual} です`,
    );
  }
  await run("tar", ["-xJf", tarball, "-C", extract]);
  await rename(join(tarballDir, "store"), store);
  await rm(tarball, { force: true });
}

/**
 * パッチを当てたNixを、ホームディレクトリ配下のストアへ入れます。
 *
 * 永続するホームディレクトリ配下のファイルには、
 * ランタイムが拡張属性を非同期に付けるので、
 * パッチを当てていない公式のNixではストアへパスを足せません。
 * 公式のインストーラもプロファイルを作る時にパスを足すので失敗し得ます。
 * 拡張属性が付かないのはtmpfsだけなので、
 * 公式のNixのtarballをtmpfsの`/var/tmp`に展開し、
 * bubblewrapでそれを`/nix`に見せて`muse-bootstrap-inside.ts`を動かします。
 *
 * 作業ディレクトリは失敗した時に消さずに残して、
 * 再実行した時に取ってきたものや書いたものを使って続きから進めます。
 * 続きから使えるように、乱数ではなく版で決まる名前にします。
 */
async function bootstrap(env: NodeJS.ProcessEnv): Promise<void> {
  const work = `/var/tmp/dotfiles-nix-bootstrap-${officialNixVersion}`;
  const extract = join(work, "tarball");
  const tarballDir = join(extract, officialNixName);
  // 使えない作業ディレクトリは残っていても続きから進めないので、
  // 続きから進めるという案内を出す範囲の外で確かめます。
  await prepareWorkDirectory(work);
  try {
    await extractOfficialNix(work, extract, tarballDir);
    // bubblewrapの中のルートは空のtmpfsにして、要るものだけを見せます。
    // ホストのルートをそのまま見せると、
    // `/nix`へマウントするためにホストのルートへディレクトリを作ってしまいます。
    // 永続するストアはホームディレクトリ配下にあるので`/home`を見せます。
    // 中で動かすスクリプトと、中のNixが読むflakeがあるので、このリポジトリも見せます。
    // 名前解決とCAのバンドルとプロキシの設定のために`/etc`と`/run`を見せます。
    // `node`はMuseのVMの`/usr/bin`にあるものを使います。
    // このプロセスが止められた時に中のNixが作業ディレクトリへ書き続けて、
    // 再実行と競合しないように、親と一緒に止めます。
    await run(
      "bwrap",
      [
        "--die-with-parent",
        ...["--ro-bind", "/usr", "/usr"],
        ...["--symlink", "usr/bin", "/bin"],
        ...["--symlink", "usr/sbin", "/sbin"],
        ...["--symlink", "usr/lib", "/lib"],
        ...["--symlink", "usr/lib64", "/lib64"],
        ...["--ro-bind", "/etc", "/etc"],
        ...["--ro-bind", "/run", "/run"],
        ...["--bind", "/home", "/home"],
        ...["--ro-bind", repository, repository],
        ...["--bind", work, work],
        ...["--bind", join(work, "nix"), "/nix"],
        ...["--proc", "/proc"],
        ...["--dev", "/dev"],
        ...["--tmpfs", "/tmp"],
        ...["--chdir", repository],
        "--",
        "node",
        // このファイルの隣にあり、見せたリポジトリの中なのでbubblewrapの中からも見えます。
        join(import.meta.dirname, "muse-bootstrap-inside.ts"),
        tarballDir,
        home,
        bootstrapNix,
      ],
      {
        env: {
          ...env,
          // flakeの入力の取得に使うGitのキャッシュなどを、
          // ホームディレクトリではなくtmpfsの作業ディレクトリに置きます。
          // ホームディレクトリ配下へのNixの書き込みは`Operation not permitted`で失敗することがあり、
          // 作業ディレクトリを残して続きから進める時に、そこで毎回止まってしまうためです。
          // 作業ディレクトリと一緒に残るので、続きから進める時にも使えます。
          XDG_CACHE_HOME: join(work, "cache"),
        },
      },
    );
  } catch (error) {
    console.error(
      `Nixのブートストラップに失敗しました。${work} を残したので、install.sh を再実行すると続きから進めます`,
    );
    throw error;
  }
  await removeTree(work);
}

/**
 * プロファイルのコマンドへのリンクを置く場所。
 *
 * エージェントのシェルは初期化ファイルを読まずに起動し、
 * MuseのVMにはPATHを足す仕組みも無いので、
 * `~/.nix-profile/bin`をPATHに入れられません。
 * PATHに入っていて書き込めるのはここだけです。
 * ルートのoverlayの上にあるのでVMの置き換えで消えますが、
 * `install.sh`を実行するたびに張り直します。
 */
const commandLinkDirectory = "/usr/local/bin";

/**
 * プロファイルのコマンドへのリンクを`commandLinkDirectory`に揃えます。
 *
 * リンクはストアのパスではなく`~/.nix-profile/bin`の中を指すので、
 * 構成を更新してもコマンドの増減が無ければ張り直さずに追従します。
 * リンク先が`~/.nix-profile/bin`の中のものを自分が張ったリンクとみなし、
 * プロファイルから消えたコマンドのリンクは消します。
 * `commandLinkDirectory`に既にある他のファイルは上書きしません。
 * `/usr/bin`のようにPATHでこの場所より後ろにある同じ名前のコマンドよりは、
 * プロファイルのものが先に見つかるようになります。
 * 手元と同じ版のコマンドを使うためなので、それで構いません。
 */
async function linkProfileCommands(): Promise<void> {
  const profileBin = join(home, ".nix-profile/bin");
  const commands = new Set(await readdir(profileBin));
  await mkdir(commandLinkDirectory, { recursive: true });
  const existing = new Set(await readdir(commandLinkDirectory));
  const isOwned = async (name: string): Promise<boolean> => {
    const path = join(commandLinkDirectory, name);
    return (await isSymbolicLink(path)) && dirname(await readlink(path)) === profileBin;
  };
  for (const name of existing) {
    if (!commands.has(name) && (await isOwned(name))) {
      await rm(join(commandLinkDirectory, name), { force: true });
    }
  }
  for (const name of commands) {
    if (!existing.has(name)) {
      await symlink(join(profileBin, name), join(commandLinkDirectory, name));
    }
  }
}

/**
 * このプロセスの環境変数に、MuseのVMのNixを使うための設定を足したもの。
 */
function nixEnvironment(): NodeJS.ProcessEnv {
  const inherited = process.env["NIX_CONFIG"];
  // 呼び出した人が渡した設定があれば、それも残します。
  const nixConfig =
    inherited == null || inherited === "" ? museNixConfig : `${inherited}\n${museNixConfig}`;
  // 適用した後はプロファイルのパッチを当てたNixを、
  // それまではGCのルートに置いたものを使います。
  // GCのルートは適用の後に消すので、その後は辿れない場所になりますが害はありません。
  const path = [
    join(home, ".nix-profile/bin"),
    "/nix/var/nix/gcroots/dotfiles-bootstrap-nix/bin",
    process.env["PATH"] ?? "",
  ].join(":");
  return { ...process.env, NIX_CONFIG: nixConfig, PATH: path };
}

async function main(args: readonly string[]): Promise<void> {
  await prepareNixRoot();
  if ((await pathExists("/nix")) && !(await isSymbolicLink("/nix"))) {
    throw new Error(
      `/nix がシンボリックリンクではありません。MuseのVMでは ${nixRoot} へのシンボリックリンクにします`,
    );
  }
  const env = nixEnvironment();
  // ブートストラップはbubblewrapの中の別の`/nix`で動くので、先に張っても影響しません。
  await replaceSymbolicLink(nixRoot, "/nix");
  // プロファイルのNixが動けば、VMが置き換わった後でも`/nix`とコマンドのリンクを張り直すだけで使えます。
  // 適用が失敗してもコマンドを使えるように、適用より前に張ります。
  // プロファイルが壊れていれば、GCのルートのNixか、ブートストラップで用意し直します。
  if (await hasProfileNix()) {
    await linkProfileCommands();
  } else if (!(await isSymbolicLink(bootstrapNix))) {
    await bootstrap(env);
  }
  // rootのNixはプロファイルを`/nix/var/nix/profiles/per-user/root`に置きます。
  // `home-manager`はプロファイルのディレクトリが無いと止まるので、先に作ります。
  await mkdir("/nix/var/nix/profiles/per-user/root", { recursive: true });
  // このリポジトリのflakeの`nixConfig`を確認せずに受け入れる理由は`install.sh`と同じです。
  // `dotfiles-install`もカレントディレクトリをflakeとして扱うので、
  // flakeの参照ではなくカレントディレクトリをこのリポジトリにします。
  await run("nix", ["run", "--accept-flake-config", ".#dotfiles-install", "--", ...args], {
    cwd: repository,
    env,
  });
  // `--help`のように適用せずに成功することもあるので、
  // プロファイルにNixが入ったことを確かめてからGCのルートを消します。
  if (await hasProfileNix()) {
    await rm(bootstrapNix, { force: true });
    // 適用でコマンドが増減しているので張り直します。
    await linkProfileCommands();
  }
}

try {
  await main(process.argv.slice(2));
} catch (error) {
  // 子プロセスの失敗は、詳しい説明を子プロセス自身が既に出しているので、
  // スタックトレースは出さずにどのコマンドが失敗したかだけを出して、終了コードを伝えます。
  if (error instanceof CommandFailure) {
    console.error(error.message);
    process.exitCode = error.exitCode;
  } else {
    throw error;
  }
}
