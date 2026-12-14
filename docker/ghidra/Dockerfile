# aw 用イメージ: 公式の aw-claude イメージに Ghidra と Ghidra MCP (pyghidra-mcp) を焼き込む。
# .aw.yml の dockerfile: で指定し、aw build でビルドする (ビルドコンテキストはこのディレクトリ)。
#
# mise.toml の GHIDRA_TOOLS_DIR ($HOME/.local/share/ghidra-tools) と同じ場所に、Ghidra (ghidra_<版>_PUBLIC) と
# MCP の venv (pyghidra-mcp-venv) を置く。scripts/setup-ghidra.sh はインストール済みと判断して飛ばす。
# Java (temurin-25) は入れない。mise.toml の tools から aw build の snapshot / 起動時の mise install で入る。
#
# 版を上げるときは mise.toml の [env] と下の ARG を揃えること。ずれていると setup-ghidra.sh が
# 新しい版をダウンロードし直す (起動のたびではなく、コンテナを作り直すたびに)。

ARG AW_BASE_IMAGE=ghcr.io/konono/aw-claude:debian12
ARG UV_VERSION=0.13

FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

# --- Ghidra の取得とデコンパイラのビルド -------------------------------------------
# ベースイメージと同じ Debian 12 でビルドする (デコンパイラと Python の glibc を合わせる)
FROM debian:bookworm-slim AS ghidra

ARG GHIDRA_VERSION=12.2
ARG GHIDRA_RELEASE_DATE=20261016
# GitHub Releases API の assets[].digest の値
ARG GHIDRA_SHA256=2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67
ARG PYGHIDRA_MCP_VERSION=0.3.0
# pyghidra-mcp 用 (JPype の wheel は 3.9〜3.13)
ARG PYTHON_VERSION=3.12

# zlib1g-dev は sleigh のビルドに要る
RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates curl unzip g++ make zlib1g-dev && \
    rm -rf /var/lib/apt/lists/*

COPY --from=uv /uv /usr/local/bin/uv

ENV TOOLS_DIR=/home/agent/.local/share/ghidra-tools
ENV GHIDRA_INSTALL_DIR=${TOOLS_DIR}/ghidra_${GHIDRA_VERSION}_PUBLIC

RUN set -eu; \
    zip=ghidra_${GHIDRA_VERSION}_PUBLIC_${GHIDRA_RELEASE_DATE}.zip; \
    curl -fsSL -o /tmp/$zip \
      "https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_${GHIDRA_VERSION}_build/$zip"; \
    echo "${GHIDRA_SHA256}  /tmp/$zip" | sha256sum -c -; \
    mkdir -p "$TOOLS_DIR"; \
    unzip -q /tmp/$zip -d "$TOOLS_DIR"; \
    rm /tmp/$zip; \
    test -d "$GHIDRA_INSTALL_DIR"

# 配布物にデコンパイラが含まれるのは linux_x86_64 だけなので、arm64 ではソースからビルドする。
# 手順は scripts/setup-ghidra.sh の「4. デコンパイラ」と同じ
RUN set -eu; \
    case "$(uname -m)" in \
      x86_64)  os_dir=linux_x86_64 ;; \
      aarch64) os_dir=linux_arm_64 ;; \
      *) echo "未対応のアーキテクチャです: $(uname -m)" >&2; exit 1 ;; \
    esac; \
    decomp="$GHIDRA_INSTALL_DIR/Ghidra/Features/Decompiler"; \
    if [ ! -x "$decomp/os/$os_dir/decompile" ]; then \
      src="$decomp/src/decompile/cpp"; \
      mkdir -p "$src/ghi_opt" "$src/sla_opt"; \
      make -C "$src" -j"$(nproc)" ARCH_TYPE= ghidra_opt sleigh_opt > /tmp/decompiler-build.log 2>&1 \
        || { tail -50 /tmp/decompiler-build.log >&2; exit 1; }; \
      mkdir -p "$decomp/os/$os_dir"; \
      cp "$src/ghidra_opt" "$decomp/os/$os_dir/decompile"; \
      cp "$src/sleigh_opt" "$decomp/os/$os_dir/sleigh"; \
      make -C "$src" clean > /dev/null; \
    fi; \
    test -x "$decomp/os/$os_dir/decompile"

# venv の python はイメージ内に置く (uv の既定の ~/.local/share/uv だと実行時のユーザーから見えない)。
# pyghidra は Ghidra 同梱の版に合わせる
ENV UV_PYTHON_INSTALL_DIR=${TOOLS_DIR}/python \
    UV_PYTHON_PREFERENCE=only-managed \
    UV_NO_CACHE=1
RUN set -eu; \
    dist="$GHIDRA_INSTALL_DIR/Ghidra/Features/PyGhidra/pypkg/dist"; \
    whl=$(ls "$dist"/pyghidra-*-py3-none-any.whl | head -1); \
    pyghidra_version=$(basename "$whl" | cut -d- -f2); \
    uv python install "$PYTHON_VERSION"; \
    uv venv -q --python "$PYTHON_VERSION" "$TOOLS_DIR/pyghidra-mcp-venv"; \
    uv pip install -q --python "$TOOLS_DIR/pyghidra-mcp-venv/bin/python" --find-links "$dist" \
      "pyghidra-mcp==$PYGHIDRA_MCP_VERSION" "pyghidra==$pyghidra_version"; \
    "$TOOLS_DIR/pyghidra-mcp-venv/bin/python" -I -c "import pyghidra_mcp, pyghidra"

# --- aw 用の最終イメージ -------------------------------------------------------
FROM ${AW_BASE_IMAGE}

USER root

# 解析でよく使うコマンド (packages.txt のうち実行時に要るもの)。
# イメージに入れておけば aw-init.sh が起動時に apt-get しなくて済む
RUN apt-get update && \
    apt-get install -y --no-install-recommends unzip file binutils python3 && \
    rm -rf /var/lib/apt/lists/*

# aw は --user <ホストの UID>:<GID> --group-add 0 で動かすので、GID 0 に書き込みを許す
# (setup-ghidra.sh のログ出力や、版を上げたときの再インストール先になる)
COPY --from=ghidra --chown=1001:0 /home/agent/.local/share/ghidra-tools /home/agent/.local/share/ghidra-tools
RUN chmod -R g=u /home/agent/.local/share/ghidra-tools

USER agent
