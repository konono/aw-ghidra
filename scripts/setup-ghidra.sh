#!/usr/bin/env bash
# Ghidra と Ghidra MCP (pyghidra-mcp) の環境構築。mise run setup から実行する (mise.toml の [env] を前提にしている)。
# 何度実行してもよい: 済んでいる手順は飛ばす。
set -euo pipefail

: "${GHIDRA_VERSION:?mise run setup から実行してください}"
: "${GHIDRA_RELEASE_DATE:?}" "${GHIDRA_SHA256:?}" "${GHIDRA_INSTALL_DIR:?}"

TOOLS_DIR="$(dirname "$GHIDRA_INSTALL_DIR")"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZIP_NAME="ghidra_${GHIDRA_VERSION}_PUBLIC_${GHIDRA_RELEASE_DATE}.zip"
ZIP_URL="https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_${GHIDRA_VERSION}_build/${ZIP_NAME}"
ZIP_PATH="$TOOLS_DIR/$ZIP_NAME"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Ghidra の Decompiler/os/ 配下のディレクトリ名
case "$(uname -s)/$(uname -m)" in
  Linux/x86_64)          OS_DIR=linux_x86_64 ;;
  Linux/aarch64)         OS_DIR=linux_arm_64 ;;
  Darwin/x86_64)         OS_DIR=mac_x86_64 ;;
  Darwin/arm64)          OS_DIR=mac_arm_64 ;;
  *) die "未対応のプラットフォームです: $(uname -s)/$(uname -m)" ;;
esac

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# --- 1. Java ------------------------------------------------------------
log "Java を確認"
java_major=$(java -XshowSettings:properties -version 2>&1 | awk -F' = ' '/java.specification.version/{print $2}')
[[ "${java_major:-0}" -ge 25 ]] || die "Java 25 以上が必要です (検出: ${java_major:-なし})。mise install を実行してください"
echo "    Java $java_major ($JAVA_HOME)"

# --- 2. システムパッケージ ----------------------------------------------------
# 配布物にデコンパイラが含まれないプラットフォームではソースからビルドする
DECOMP_DIR="$GHIDRA_INSTALL_DIR/Ghidra/Features/Decompiler"
need_build() { [[ ! -x "$DECOMP_DIR/os/$OS_DIR/decompile" ]]; }

missing=()
for cmd in curl unzip; do command -v "$cmd" >/dev/null || missing+=("$cmd"); done
# linux_x86_64 / win_x86_64 は同梱。展開前は判断できないので、それ以外はビルド用ツールも確認する
if [[ "$OS_DIR" != linux_x86_64 ]] && need_build; then
  for cmd in g++ make; do command -v "$cmd" >/dev/null || missing+=("$cmd"); done
  # sleigh_opt のビルドに zlib.h が必要 (Linux)
  if [[ "$(uname -s)" == Linux && ! -f /usr/include/zlib.h ]]; then missing+=("zlib.h"); fi
fi

if ((${#missing[@]})); then
  log "不足しているもの: ${missing[*]}"
  if command -v apt-get >/dev/null && sudo -n true 2>/dev/null; then
    pkgs=()
    for m in "${missing[@]}"; do
      case "$m" in zlib.h) pkgs+=(zlib1g-dev) ;; *) pkgs+=("$m") ;; esac
    done
    sudo -n apt-get update -qq
    sudo -n apt-get install -y -qq "${pkgs[@]}" >/dev/null
  else
    die "上記をインストールしてから再実行してください (Debian 系なら apt-get install curl unzip g++ make zlib1g-dev, macOS なら xcode-select --install)"
  fi
fi

# --- 3. ダウンロードと検証 --------------------------------------------------
mkdir -p "$TOOLS_DIR"
if [[ -d "$GHIDRA_INSTALL_DIR" ]]; then
  log "Ghidra $GHIDRA_VERSION は展開済み: $GHIDRA_INSTALL_DIR"
else
  if [[ ! -f "$ZIP_PATH" ]] || [[ "$(sha256 "$ZIP_PATH")" != "$GHIDRA_SHA256" ]]; then
    log "ダウンロード: $ZIP_URL"
    curl -fL --progress-bar -o "$ZIP_PATH.part" "$ZIP_URL"
    mv "$ZIP_PATH.part" "$ZIP_PATH"
  fi
  log "SHA-256 を検証"
  actual=$(sha256 "$ZIP_PATH")
  [[ "$actual" == "$GHIDRA_SHA256" ]] || { rm -f "$ZIP_PATH"; die "SHA-256 が一致しません (期待: $GHIDRA_SHA256, 実際: $actual)"; }

  log "展開: $TOOLS_DIR"
  tmp=$(mktemp -d "$TOOLS_DIR/.extract.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  unzip -q "$ZIP_PATH" -d "$tmp"
  mv "$tmp/$(basename "$GHIDRA_INSTALL_DIR")" "$GHIDRA_INSTALL_DIR"
fi

# --- 4. デコンパイラ (ネイティブ) ---------------------------------------------
if need_build; then
  log "$OS_DIR 用のデコンパイラが同梱されていないためビルド"
  src="$DECOMP_DIR/src/decompile/cpp"
  # -j の並列ビルドでは出力ディレクトリの作成が競合するので先に作る
  mkdir -p "$src/ghi_opt" "$src/sla_opt"
  # Makefile は x86_64 以外の Linux で -m32 を付けるため ARCH_TYPE を空で上書きする。
  # Ghidra から使うのは ghidra_opt (decomp_opt はコマンドライン版で別物)
  jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
  make -C "$src" -j"$jobs" ARCH_TYPE= ghidra_opt sleigh_opt > "$TOOLS_DIR/decompiler-build.log" 2>&1 \
    || die "ビルドに失敗しました。ログ: $TOOLS_DIR/decompiler-build.log"
  mkdir -p "$DECOMP_DIR/os/$OS_DIR"
  cp "$src/ghidra_opt" "$DECOMP_DIR/os/$OS_DIR/decompile"
  cp "$src/sleigh_opt" "$DECOMP_DIR/os/$OS_DIR/sleigh"
else
  log "デコンパイラは配置済み: $DECOMP_DIR/os/$OS_DIR/decompile"
fi

# --- 5. Ghidra MCP (pyghidra-mcp) --------------------------------------------
# Claude Code からは .mcp.json → scripts/ghidra-mcp.sh 経由で stdio 起動される
: "${PYGHIDRA_MCP_VERSION:?}"
MCP_VENV="$TOOLS_DIR/pyghidra-mcp-venv"
# pyghidra は Ghidra 同梱の版に合わせる (違う版だと Ghidra の Python API と噛み合わない恐れがある)
PYGHIDRA_DIST="$GHIDRA_INSTALL_DIR/Ghidra/Features/PyGhidra/pypkg/dist"
pyghidra_whl=$(ls "$PYGHIDRA_DIST"/pyghidra-*-py3-none-any.whl 2>/dev/null | head -1)
[[ -n "$pyghidra_whl" ]] || die "Ghidra 同梱の pyghidra が見つかりません: $PYGHIDRA_DIST"
pyghidra_version=$(basename "$pyghidra_whl" | cut -d- -f2)

installed() { "$MCP_VENV/bin/python" -I -c "import importlib.metadata as m; print(m.version('$1'))" 2>/dev/null || true; }
if [[ "$(installed pyghidra-mcp)" == "$PYGHIDRA_MCP_VERSION" && "$(installed pyghidra)" == "$pyghidra_version" ]]; then
  log "pyghidra-mcp $PYGHIDRA_MCP_VERSION はインストール済み: $MCP_VENV"
else
  log "pyghidra-mcp $PYGHIDRA_MCP_VERSION (pyghidra $pyghidra_version) をインストール: $MCP_VENV"
  command -v uv >/dev/null || die "uv がありません。mise install を実行してください"
  [[ -x "$MCP_VENV/bin/python" ]] || uv venv -q "$MCP_VENV"
  uv pip install -q --python "$MCP_VENV/bin/python" --find-links "$PYGHIDRA_DIST" \
    "pyghidra-mcp==$PYGHIDRA_MCP_VERSION" "pyghidra==$pyghidra_version"
fi

# .mcp.json のサーバは本来、初回起動時に承認が必要。このディレクトリでは ghidra を承認済みにしておく
# (settings.local.json は各自のローカル設定なので、既にある場合は上書きしない)
CLAUDE_LOCAL="$ROOT_DIR/.claude/settings.local.json"
if [[ ! -f "$CLAUDE_LOCAL" ]]; then
  mkdir -p "$(dirname "$CLAUDE_LOCAL")"
  printf '{\n  "enabledMcpjsonServers": ["ghidra"]\n}\n' > "$CLAUDE_LOCAL"
  log "MCP サーバ ghidra を承認済みに設定: $CLAUDE_LOCAL"
elif ! grep -q '"ghidra"' "$CLAUDE_LOCAL"; then
  log "注意: $CLAUDE_LOCAL の enabledMcpjsonServers に \"ghidra\" を追加すると承認を省けます"
fi

# --- 6. 動作確認 -----------------------------------------------------------
log "動作確認"
java -cp "$GHIDRA_INSTALL_DIR/support/LaunchSupport.jar" LaunchSupport "$GHIDRA_INSTALL_DIR" \
  -java_home_check "$JAVA_HOME" || die "Ghidra がこの JDK を受け付けません: $JAVA_HOME"
# 引数なしの decompile は stdin のプロトコル待ちになるので、即 EOF を与えて起動できることだけ確認する
"$DECOMP_DIR/os/$OS_DIR/decompile" </dev/null >/dev/null 2>&1 || true
file_out=$(file "$DECOMP_DIR/os/$OS_DIR/decompile" 2>/dev/null || echo "(file コマンドなし)")
echo "    decompile: ${file_out#*: }"
# MCP サーバを stdio で起動し、initialize とツール一覧の取得ができるか確認する
"$MCP_VENV/bin/python" -I "$ROOT_DIR/scripts/check-ghidra-mcp.py" 2>"$TOOLS_DIR/check-ghidra-mcp.log" | sed 's/^/    /' \
  || die "MCP サーバの起動確認に失敗しました。ログ: $TOOLS_DIR/check-ghidra-mcp.log"

cat <<EOF

Ghidra $GHIDRA_VERSION のセットアップが完了しました。
  GUI:      $GHIDRA_INSTALL_DIR/ghidraRun
  Headless: mise exec -- $GHIDRA_INSTALL_DIR/support/analyzeHeadless <project_dir> <project_name> -import <binary>
  MCP:      このディレクトリで claude を起動すると ghidra サーバ (pyghidra-mcp) が使えます (/mcp で確認)
EOF
