# Ghidra 解析ワークスペース (aw + Claude Code + Ghidra MCP)

[aw](https://github.com/konono/aw) のコンテナで Claude Code を起動し、Ghidra MCP ([pyghidra-mcp](https://github.com/clearbluejar/pyghidra-mcp)) を使ってバイナリを解析するためのワークスペース。

- Ghidra 12.2 / pyghidra-mcp 0.3.0 / Java (Temurin 25)
- linux/amd64, linux/arm64 で動く (arm64 ではデコンパイラをソースからビルドする)

## aw のインストール

前提として、[Podman](https://podman.io/docs/installation) か [Docker](https://docs.docker.com/get-docker/) が必要
(aw のデフォルトは Podman。Docker を使う場合は `~/.config/aw/config.yml` に `container_runtime: docker` を書く)。

```bash
# Go 1.25+ がある場合
go install github.com/konono/aw@latest

# Go がない場合 (GitHub Releases のバイナリを ~/.local/bin に入れる。linux / macOS, amd64 / arm64)
curl -fsSL https://raw.githubusercontent.com/konono/aw/main/install.sh | bash
```

### Linux でルートレス Podman を使う場合だけ: linger を有効にする

ルートレス Podman は systemd のユーザーセッションを使うので、SSH ログインなどでセッションがないとイメージのビルドが
`sd-bus call: Interactive authentication required.: Permission denied` で失敗する。それを防ぐ設定で、どこで要るかは環境で変わる。

| 環境 | 必要か | 実行する場所 |
|---|---|---|
| Linux で Podman を直接使う (ルートレス) | 必要 | その Linux マシンのターミナル。aw を実行するユーザーで (コンテナの中ではない) |
| Linux で Podman を root で使う / Docker を使う | 不要 | — |
| macOS / Windows の Podman (podman machine) | 不要 | — (VM の `core` ユーザーは最初から linger が有効) |
| macOS / Windows の Docker Desktop | 不要 | — |

Linux マシンで次を実行する。一度実行すれば再起動後も有効。

```bash
podman info --format '{{.Host.Security.Rootless}}'   # true ならルートレス
loginctl show-user "$(whoami)" -p Linger              # Linger=yes なら設定済み
sudo loginctl enable-linger "$(whoami)"               # Linger=no のときだけ
```

macOS / Windows でも同じエラーが出たら、podman machine の VM の中で確かめる。`$(whoami)` と書くと手元の Mac / Windows の
ユーザー名に展開されてしまうので、VM のユーザー名 `core` をそのまま書く。

```bash
podman machine ssh 'loginctl show-user core -p Linger'
podman machine ssh 'sudo loginctl enable-linger core'   # Linger=no のときだけ
```

### Claude Code の認証

コンテナ内の Claude Code はホストとは別に認証が要る。最初に一度だけ実行する (トークンは `~/.agent-workspace/claude/` に残る)。

```bash
aw auth login claude
aw doctor   # ランタイム・認証・設定をまとめて確認
```

このディレクトリで初めて aw を起動すると、`.aw.yml` の `dockerfile:` を信頼するか聞かれるので `y` と答える。
詳しくは [aw の README](https://github.com/konono/aw) を参照。

## 使い方

解析したいバイナリを `samples/` に置いてから、どちらかで起動する。

### A. すぐ試す: `aw claude`

```bash
aw claude
```

aw の公式イメージで起動し、起動時に `mise install` → `mise run setup` が Ghidra のダウンロード、
デコンパイラのビルド (arm64 のみ)、pyghidra-mcp のインストールを行う。準備は不要だが、コンテナを作るたびに数分かかる。

### B. 繰り返し使う: `aw ghidra`

```bash
aw build ghidra   # 初回と、Dockerfile / mise.toml を変えたときだけ
aw ghidra
```

`docker/ghidra/Dockerfile` で Ghidra と pyghidra-mcp を焼き込んだイメージを作る。`aw build` は mise のツール (Java など) も
焼き込み、ビルドしたイメージ名を `.aw.yml` の `image:` に書き足す。以降の起動ではインストールが走らないのですぐ使える。

### 解析を始める

claude が立ち上がったら `/mcp` で `ghidra` が connected になっていることを確かめる
(`.mcp.json` のサーバの承認を求められたら承認する)。例えば次のように頼む。

```
samples/foo を Ghidra に取り込んで、main 関数から処理の流れを調べて
```

## ファイル構成

| パス | 役割 |
|---|---|
| `.aw.yml` | aw のプロファイル `ghidra` (カスタム Dockerfile を使う) |
| `docker/ghidra/Dockerfile` | 公式の aw-claude イメージに Ghidra と pyghidra-mcp を焼き込む |
| `mise.toml` | Java / Python / uv と Ghidra の版。`mise install` 後に `mise run setup` が走る |
| `packages.txt` | コンテナに入れる OS パッケージ (aw が起動時に入れる) |
| `scripts/setup-ghidra.sh` | Ghidra と pyghidra-mcp の環境構築 (済んでいる手順は飛ばす) |
| `scripts/ghidra-mcp.sh` | `.mcp.json` から呼ばれ、pyghidra-mcp を stdio で起動する |
| `scripts/check-ghidra-mcp.py` | MCP サーバの起動確認 (setup から呼ばれる) |
| `.mcp.json` | Claude Code に `ghidra` サーバを登録する (`setup-ghidra.sh` が `.claude/settings.local.json` で承認済みにする) |
| `CLAUDE.md` | Claude Code 向けの MCP の使い方メモ |

`samples/` (バイナリ)、`work/` (Ghidra プロジェクト)、`tools/` (旧版の setup が作った Ghidra 本体) は各自の環境で作られるもので、共有しない。

## 注意

- 同じディレクトリで 2 つの claude / aw コンテナを同時に動かすと、後から起動した方の MCP は Ghidra プロジェクトのロックが取れずに失敗する
- Ghidra の版を上げるときは `mise.toml` の `[env]` と `docker/ghidra/Dockerfile` の `ARG` を揃え、`aw build ghidra` し直す
- aw を使わない場合も、mise があれば `mise install` (または `mise run setup`) で同じ環境を作れる。Ghidra は `~/.local/share/ghidra-tools` に入る
- ホストで `claude` を直接起動すると、ホストに環境がない (`mise install` していない) 場合は `ghidra` MCP が `CONNECTION_CLOSED` で接続できない。aw のコンテナの中で使うか、ホストでも `mise install` する。コンテナ内で作った `tools/` の venv はホスト (特に macOS) では動かない
