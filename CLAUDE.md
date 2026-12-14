# Ghidra 解析ワークスペース

Ghidra でバイナリを解析する作業ディレクトリ。解析対象のバイナリは `samples/` に置く（git には入れない）。

## Ghidra MCP (`ghidra` サーバ, pyghidra-mcp)

- Ghidra プロジェクトは `work/ghidra-mcp/` にあり、取り込んだバイナリは再起動後も残る。新しいバイナリは `import_binary` で取り込む（解析はバックグラウンドで進むので、`list_project_binaries` の `analysis_complete` を確認してから使う）
- `binary_name` は `list_project_binaries` が返す名前（`/<ファイル名>-<ハッシュ>` の形）を使う
- Go バイナリの関数は名前空間付きで登録されている。`decompile_function` には `main::main.main` のように `名前空間::名前` で渡すか、`search_symbols_by_name` で引いたアドレス (`0x...`) を渡す。`main.main` だけでは見つからない
- Ghidra プロジェクトは同時に 1 プロセスしか開けない。同じディレクトリで別の claude / aw コンテナが MCP を起動していると `LockException: Unable to lock project!` で失敗する
