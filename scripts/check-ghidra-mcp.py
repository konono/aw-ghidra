"""ghidra-mcp.sh を stdio で起動し、MCP として応答するか確認する。

usage: mise exec -- sh -c '"$GHIDRA_TOOLS_DIR/pyghidra-mcp-venv/bin/python" -I scripts/check-ghidra-mcp.py "$@"' _ [BINARY_PATH FUNCTION]
BINARY_PATH と FUNCTION を渡すと、そのバイナリを取り込み、解析が終わるのを待ってデコンパイルまで試す。
"""
import asyncio
import json
import re
import sys
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

ROOT = Path(__file__).resolve().parent.parent
TIMEOUT_SEC = 1200


def text(result):
    return "\n".join(c.text for c in result.content if getattr(c, "text", None))


async def main(argv):
    server_args = [str(ROOT / "scripts/ghidra-mcp.sh")]
    if argv:
        server_args.append(str(Path(argv[0]).resolve()))
    params = StdioServerParameters(command="bash", args=server_args, cwd=str(ROOT))
    async with stdio_client(params) as (read, write):
        async with ClientSession(read, write) as session:
            info = await session.initialize()
            print(f"server: {info.server_info.name} {info.server_info.version}")
            tools = await session.list_tools()
            print(f"tools ({len(tools.tools)}): {', '.join(t.name for t in tools.tools)}")
            if len(argv) != 2:
                programs = json.loads(text(await session.call_tool("list_project_binaries", {})))["programs"]
                print("binaries:", ", ".join(p["name"] for p in programs) or "(none)")
                return

            func = argv[1]
            loop = asyncio.get_running_loop()
            deadline = loop.time() + TIMEOUT_SEC
            while True:
                programs = json.loads(text(await session.call_tool("list_project_binaries", {})))["programs"]
                ready = [p for p in programs if p.get("analysis_complete")]
                if ready:
                    break
                if loop.time() > deadline:
                    sys.exit(f"解析が {TIMEOUT_SEC} 秒以内に終わりませんでした: {programs}")
                await asyncio.sleep(10)
            binary = ready[0]["name"]
            print(f"binary: {binary} (analysis_complete)")
            # Go バイナリでは関数が名前空間付き (例: 名前空間 main の main.main) で登録され、
            # decompile_function に名前で渡すと見つからないため、シンボル検索でアドレスを引く
            found = json.loads(text(await session.call_tool(
                "search_symbols_by_name",
                {"binary_name": binary, "query": f"^{re.escape(func)}$", "functions_only": True, "limit": 1},
            )))["symbols"]
            if not found:
                sys.exit(f"関数が見つかりません: {func}")
            address = "0x" + found[0]["address"]
            r = await session.call_tool("decompile_function", {"binary_name": binary, "name_or_address": address})
            result = json.loads(text(r))
            print(f"decompile {func} @ {address}:", result["code"][:600])
            if r.is_error or result.get("error"):
                sys.exit(f"デコンパイルに失敗しました: {result.get('error')}")


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1:]))
