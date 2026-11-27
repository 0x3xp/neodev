#!/usr/bin/env python3
"""Generate a compact Lua index of Win32 API prototypes from MinGW-w64 headers."""

from __future__ import annotations

import os
import re
import subprocess
import sys

HEADERS_SOURCE = r"""
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <winsock2.h>
#include <ws2tcpip.h>
#include <winhttp.h>
#include <wininet.h>
#include <tlhelp32.h>
#include <psapi.h>
#include <dbghelp.h>
#include <wincrypt.h>
#include <bcrypt.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <shlobj.h>
#include <wtsapi32.h>
#include <iphlpapi.h>
#include <userenv.h>
#include <sddl.h>
#include <aclapi.h>
#include <dpapi.h>
#include <lm.h>
#include <winternl.h>
#include <ntsecapi.h>
#include <winsvc.h>
#include <winreg.h>
"""

IGNORE_HEADERS = {
    "stddef.h", "stdarg.h", "stdint.h", "stdbool.h", "float.h", "limits.h",
    "crtdefs.h", "_mingw.h", "_mingw_mac.h", "_mingw_secapi.h", "_mingw_unicode.h",
    "vadefs.h", "sdks/_mingw_ddk.h", "ctype.h", "stdio.h", "stdlib.h", "string.h",
    "strings.h", "wchar.h", "wctype.h", "math.h", "errno.h", "time.h", "malloc.h",
    "inttypes.h", "memory.h", "excpt.h", "setjmp.h", "signal.h", "corecrt.h",
    "corecrt_startup.h", "corecrt_stdio_config.h", "corecrt_wstdlib.h",
    "pthread.h", "sched.h", "process.h", "io.h", "fcntl.h", "sys/stat.h",
    "sys/types.h", "xmmintrin.h", "emmintrin.h", "immintrin.h", "intrin.h",
    "intrin-impl.h", "psdk_inc/_ip_types.h", "psdk_inc/_socket_types.h",
}

DECL_RE = re.compile(r"^(.+?)\b([A-Za-z_][A-Za-z0-9_]*)\s*\((.*)\)\s*;$")


def strip_attrs(text: str) -> str:
    while "__attribute__" in text:
        idx = text.find("__attribute__")
        start = text.find("(", idx)
        if start == -1:
            break
        depth = 0
        pos = start
        while pos < len(text):
            if text[pos] == "(":
                depth += 1
            elif text[pos] == ")":
                depth -= 1
                if depth == 0:
                    pos += 1
                    break
            pos += 1
        text = text[:idx] + " " + text[pos:]
    text = re.sub(
        r"\b(__extension__|__restrict__|__restrict|__inline__|__inline|inline|extern|__declspec\s*\([^)]*\))\b",
        " ",
        text,
    )
    return re.sub(r"\s+", " ", text).strip()


def lua_str(val: str) -> str:
    return (
        '"'
        + val.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "")
        + '"'
    )


def extract_apis() -> dict[str, tuple[str, str, str]]:
    proc = subprocess.run(
        ["x86_64-w64-mingw32-gcc", "-E", "-x", "c", "-"],
        input=HEADERS_SOURCE,
        text=True,
        capture_output=True,
        check=True,
    )

    cur_header = ""
    in_win = False
    brace_depth = 0
    buf: list[str] = []
    statements: list[tuple[str, str]] = []

    for raw_line in proc.stdout.splitlines():
        if raw_line.startswith("# "):
            m = re.match(r'^#\s+\d+\s+"([^"]+)"', raw_line)
            if m:
                path = m.group(1).replace("\\", "/")
                if "/mingw-w64/include/" in path or "/x86_64-w64-mingw32/include/" in path:
                    rel = path.split("/include/")[-1]
                    if rel != cur_header:
                        buf.clear()
                    cur_header = rel
                    in_win = (
                        rel not in IGNORE_HEADERS
                        and not rel.startswith("c++/")
                        and not rel.startswith("sys/")
                    )
                else:
                    in_win = False
                    buf.clear()
            continue

        if not in_win:
            continue

        line = raw_line.strip()
        if not line:
            continue

        # Track struct/enum/inline-function braces so outer declarations aren't dropped
        if "{" in line or "}" in line or brace_depth > 0:
            brace_depth += line.count("{") - line.count("}")
            if brace_depth < 0:
                brace_depth = 0
            buf.clear()
            continue

        buf.append(line)
        if ";" in line:
            joined = " ".join(buf)
            buf.clear()
            for part in joined.split(";"):
                part = part.strip()
                if part and "(" in part and ")" in part:
                    statements.append((cur_header, part + ";"))

    apis: dict[str, tuple[str, str, str]] = {}
    for hdr, raw_stmt in statements:
        stmt = strip_attrs(raw_stmt)
        if stmt.startswith("typedef ") or "(*" in stmt or "( *" in stmt:
            continue
        m = DECL_RE.match(stmt)
        if not m:
            continue
        ret, name, params = m.group(1).strip(), m.group(2).strip(), m.group(3).strip()
        if name.startswith("_") or name.startswith("mingw_") or len(name) < 3:
            continue
        # Normalize comma spacing in parameters
        params = re.sub(r"\s*,\s*", ", ", params)
        if name not in apis:
            apis[name] = (ret, params, hdr)

    return apis


def main() -> int:
    out_path = (
        sys.argv[1]
        if len(sys.argv) > 1
        else os.path.expanduser("~/neodev/nvim/lua/configs/win32_index.lua")
    )
    apis = extract_apis()
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("-- Auto-generated by scripts/gen_win32_index.py from MinGW-w64 headers.\n")
        f.write("-- Format: { name, return_type, params, header }\n")
        f.write("return {\n")
        for name in sorted(apis):
            ret, params, hdr = apis[name]
            f.write(
                f"  {{ {lua_str(name)}, {lua_str(ret)}, {lua_str(params)}, {lua_str(hdr)} }},\n"
            )
        f.write("}\n")
    print(f"Wrote {len(apis)} Win32 API entries to {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
