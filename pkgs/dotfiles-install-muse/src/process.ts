/**
 * 子プロセスとファイルの扱いのうち、
 * `muse.ts`と`muse-bootstrap-inside.ts`の両方で使うもの。
 */

import { spawn, type StdioOptions } from "node:child_process";
import { lstat, rename, symlink } from "node:fs/promises";
import { constants } from "node:os";

/**
 * 子プロセスが失敗したことを表す例外。
 * 失敗の詳しい説明は子プロセス自身が標準エラー出力へ出しているので、
 * ここではどのコマンドがどう終わったかだけを持ちます。
 */
export class CommandFailure extends Error {
  /**
   * このプロセスの終了コードに使う値。
   * シグナルで止まった時は、シェルと同じく128にシグナルの番号を足した値です。
   */
  readonly exitCode: number;

  constructor(command: string, exitCode: number, signal: NodeJS.Signals | null) {
    super(
      signal == null
        ? `${command} が終了コード ${String(exitCode)} で失敗しました`
        : `${command} がシグナル ${signal} で止まりました`,
    );
    this.name = "CommandFailure";
    this.exitCode = exitCode;
  }
}

interface RunOptions {
  /**
   * コマンドのカレントディレクトリ。指定が無ければこのプロセスのものを引き継ぎます。
   */
  readonly cwd?: string;
  readonly env?: NodeJS.ProcessEnv;
  readonly stdio?: StdioOptions;
}

/**
 * コマンドを走らせて、終わるのを待ちます。
 * 標準入出力は、指定が無ければこのプロセスのものを引き継ぎます。
 * 失敗したら`CommandFailure`を投げます。
 */
export async function run(
  command: string,
  args: readonly string[],
  options: RunOptions = {},
): Promise<void> {
  const child = spawn(command, args, {
    cwd: options.cwd,
    env: options.env ?? process.env,
    stdio: options.stdio ?? "inherit",
  });
  await waitSuccess(command, child);
}

/**
 * コマンドを走らせて、標準出力を返します。
 * 標準エラー出力はこのプロセスのものを引き継ぎます。
 * 失敗したら`CommandFailure`を投げます。
 */
export async function capture(
  command: string,
  args: readonly string[],
  options: Omit<RunOptions, "stdio"> = {},
): Promise<string> {
  const child = spawn(command, args, {
    cwd: options.cwd,
    env: options.env ?? process.env,
    stdio: ["inherit", "pipe", "inherit"],
  });
  const chunks = child.stdout.toArray();
  await waitSuccess(command, child);
  return Buffer.concat(await chunks).toString("utf8");
}

/**
 * 子プロセスが終わるのを待ちます。
 * 起動できなかった時や、0以外で終わった時やシグナルで止まった時は例外を投げます。
 */
export async function waitSuccess(command: string, child: ReturnType<typeof spawn>): Promise<void> {
  const { code, signal } = await new Promise<{
    code: number | null;
    signal: NodeJS.Signals | null;
  }>((resolve, reject) => {
    child.once("error", reject);
    // `close`は標準入出力が閉じるのも待つので、
    // 標準出力を別のプロセスへ渡した時は来ないことがあります。
    // 出力を読む`capture`は読み終わるのを別に待つので、プロセスの終了だけを待ちます。
    child.once("exit", (exitCode, exitSignal) => {
      resolve({ code: exitCode, signal: exitSignal });
    });
  });
  if (signal != null) {
    throw new CommandFailure(command, 128 + constants.signals[signal], signal);
  }
  if (code !== 0) {
    // `exit`はシグナルで止まった時以外は終了コードを渡すので、ここでは`null`になりません。
    throw new CommandFailure(command, code ?? 1, null);
  }
}

/**
 * パスに何か(壊れたシンボリックリンクも含む)があるか。
 * シンボリックリンクは辿りません。
 */
export async function pathExists(path: string): Promise<boolean> {
  try {
    await lstat(path);
    return true;
  } catch (error) {
    if (isErrnoException(error) && error.code === "ENOENT") {
      return false;
    }
    throw error;
  }
}

/**
 * パスがシンボリックリンクか。
 * リンク先が無くても、リンク自体があれば真です。
 */
export async function isSymbolicLink(path: string): Promise<boolean> {
  try {
    return (await lstat(path)).isSymbolicLink();
  } catch (error) {
    if (isErrnoException(error) && error.code === "ENOENT") {
      return false;
    }
    throw error;
  }
}

/**
 * `ln -sfn`と同じく、パスをシンボリックリンクにします。
 * 隣に作ってから`rename`で置き換えるので、途中でリンクが無い瞬間がありません。
 */
export async function replaceSymbolicLink(target: string, path: string): Promise<void> {
  const temporary = `${path}.dotfiles-install-${String(process.pid)}`;
  await symlink(target, temporary);
  await rename(temporary, path);
}

/**
 * システムコールの失敗で、`code`にエラーの名前を持つ例外か。
 */
export function isErrnoException(error: unknown): error is NodeJS.ErrnoException {
  return error instanceof Error && "code" in error;
}
