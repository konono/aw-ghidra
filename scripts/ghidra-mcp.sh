#!/usr/bin/env bash
# pyghidra-mcp を stdio で起動する。.mcp.json から Claude Code が実行する。
# 引数はそのまま pyghidra-mcp に渡す (解析対象のバイナリのパスなど)。
# stdout は MCP の通信路なので、このスクリプトからは stdout に何も出さないこと。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# mise.toml の [env] と tools (JAVA_HOME, GHIDRA_INSTALL_DIR) を読み込む
eval "$(mise env -s bash)"

# setup-ghidra.sh が venv を作る場所 (Ghidra と同じディレクトリ)
VENV="$(dirname "$GHIDRA_INSTALL_DIR")/pyghidra-mcp-venv"
[[ -x "$VENV/bin/pyghidra-mcp" ]] || { echo "pyghidra-mcp がありません。mise run setup を実行してください" >&2; exit 1; }

exec "$VENV/bin/pyghidra-mcp" \
  --transport stdio \
  --project-path "$ROOT/work/ghidra-mcp" \
  --project-name ghidra_test \
  "$@"
