/**
  OpenCodeにtailnet越しのOllamaをproviderとして登録するモジュール。
  モデルごとのcontextの長さも合わせて渡す。

  なぜ長さを渡すか:
    OpenCodeは`ollama`というproviderのモデルを接続先の`/api/tags`から自動で発見するので、
    設定に書かなかったモデルも一覧に現れる。
    発見したモデルの`context`には`/api/show`の`*.context_length`を使うが、
    これはGGUFに書かれたモデルの最大長で、
    Ollamaが実際に確保する長さではない。
    Qwen4では1048576と報告されるが、
    実際はモデルの`num_ctx`の長さで動いているため、
    `limit`を書かないとOpenCodeが使用率がまだ低いと見ている時点でcontextが溢れ、
    会話の圧縮も始まらない。

  `lib/ollama-context.nix`の長さの表は、
  `lib/ollama-model-names.nix`の全ての役割のモデルを過不足なく持つことを確かめてあるので、
  表をそのまま写せば全てのモデルに`limit`が付く。
  埋め込みのモデルは`completion`の能力を持たず発見されないので、
  長さの表に無く対象にもならない。

  `context`はモデルが一度に保持できるトークンの総数で、
  `output`は1回の応答の上限。
  配分の考え方は`lib/ollama-context.nix`にある。
*/
{ lib, localLib, ... }:
let
  inherit (localLib) ollamaContext;

  # 接続するOllamaのホストと、そのホストのアクセラレータ。
  # bulletを名指しするのはGPU推論を使いたいためで、
  # 他のホストのOllamaはコーディングに使える速度が出ない。
  #
  # 2つを組にして置くのは、
  # contextの長さもモデルの一覧もアクセラレータから引くためです。
  # ホスト名の隣で決めておかないと、
  # 接続先を変えた時に片方だけが古いまま残り、
  # CPUのホストへCUDAの前提を宣言したproviderが静かに生まれます。
  ollamaHostName = "bullet";
  ollamaAccelerator = "cuda";

  # OllamaのTailscale Service経由のURL。
  baseUrl = localLib.ollamaTailscaleUrl {
    hostName = ollamaHostName;
    inherit (localLib) tailnet;
  };
in
{
  # bulletのOllamaをOpenAI互換APIの素のproviderとして登録します。
  # `ollama launch opencode`のハーネス経由ではなく通常のAPI呼び出しで利用します。
  # Tailscale ServiceのURLを使うことでbullet以外のクライアントからも同じ設定で使えます。
  programs.opencode.settings.provider.ollama = {
    npm = "@ai-sdk/openai-compatible";
    name = "Ollama (${ollamaHostName})";
    options.baseURL = "${baseUrl}/v1";
    models = lib.mapAttrs (
      _: length:
      let
        budget = ollamaContext.budget length;
      in
      {
        limit = {
          inherit (budget) context output;
        };
      }
    ) ollamaContext.length.${ollamaAccelerator};
  };
}
