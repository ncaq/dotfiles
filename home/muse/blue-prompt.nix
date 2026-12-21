# blue-promptのスキルをMuseのカスタムスキルとして接続します。
# Claude CodeとOpenCode向けの接続は`home/core/llm-skill.nix`が全環境で行いますが、
# Muse向けはこのVMにだけ要るのでここで有効化します。
{
  blue-prompt.muse.enable = true;
}
