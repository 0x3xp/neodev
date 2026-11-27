# ⚙️ Language Tooling: C, C++, Rust, and Assembly

This document explains how language servers, linters, and formatters are configured for each language in this setup.

---

## 1. C and C++ (`clangd`)

### Features
- AST indexing for instant symbol navigation
- Clang-Tidy integration for static analysis and bug prevention
- Header insertion and completion (`#include` suggestions)
- Function parameter placeholders

### Compile Commands (`compile_commands.json`)
For large projects or custom Makefiles, generate a `compile_commands.json` compilation database so `clangd` knows all include paths:

```bash
# CMake projects
cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON -B build

# Makefile projects using Bear
bear -- make

# Makefile projects using compiledb
compiledb make
```
Symlink or copy `compile_commands.json` to your project root. `clangd` detects it automatically.

### Windows Security Research (MinGW-w64 & NTAPI)
- **Automatic Win32 Detection**: Standalone C/C++ files containing `#include <windows.h>`, `<winternl.h>`, `<winhttp.h>`, `<tlhelp32.h>`, etc. automatically configure `clangd` for `x86_64-w64-mingw32` (when no `.clangd` or `compile_commands.json` is present), giving full AST completion, prototypes, parameter placeholders, hover docs (`K`), and signature help (`<A-s>` / `<leader>ls`).
- **Always-On Win32 & NTAPI Completion**: An offline `winapi` `nvim-cmp` source indexes 7,000+ MinGW Win32 APIs plus curated undocumented NTAPIs (`NtAllocateVirtualMemory`, `NtCreateThreadEx`, `NtProtectVirtualMemory`, `LdrLoadDll`, `EtwEventWrite`, etc.) with DLLs, linker flags (`-luser32`, `-lwinhttp`, etc.), and dynamic `typedef` snippets — even before `#include <windows.h>` is written.
- **Commands & Shortcuts**:
  - `<leader>ws` / `:WinAPI` — Telescope Win32/NTAPI prototype & security reference (`<CR>` inserts call, `<C-t>` inserts dynamic `typedef`).
  - `<leader>wt` / `:Win32Target` — Cycle `clangd` target (`x86_64-w64-mingw32` ↔ `i686-w64-mingw32` ↔ native Linux).
  - `<leader>wc` / `:Win32Clangd [x64|x86]` — Generate a `.clangd` file for MinGW-w64 in your project root.

### Formatting
Press **`<leader>fm`** to format your code using `clang-format` according to your project's `.clang-format` rules.

---

## 2. Rust (`rust-analyzer`)

### Features
- **Clippy on Save**: Diagnostics are run via `cargo clippy --all-features`, flagging inefficiencies, unidiomatic patterns, and safety hazards.
- **Procedural Macros**: Macro expansion and attribute evaluation are enabled out of the box.
- **Inlay Hints**: Displays inferred types, parameter names, and closure return types inline.

### Toggling Inlay Hints
When reading dense code or long iterator pipelines, press:
```text
<leader>ih
```
This toggles inline type hints on and off so your buffer stays readable.

### Formatting
Press **`<leader>fm`** to format the buffer using `rustfmt`.

---

## 3. Assembly (`asm-lsp`)

### Features
- Supports **x86**, **x86_64**, **ARM**, **AArch64**, **NASM**, and **GAS** syntax.
- **Opcode Documentation**: Place cursor over any assembly instruction (e.g. `movzx`, `syscall`, `lea`, `test`, `je`) and press **`K`** to display:
  - Instruction description & purpose
  - Operand forms & restrictions
  - Modified CPU status flags (`ZF`, `CF`, `SF`, etc.)
- Register documentation and validation.

### Custom Configuration (`.asm-lsp.toml`)
If you work primarily with a specific target architecture (such as ARM64 or AVR), generate a local configuration in your project root:
```bash
asm-lsp gen-config
```
This generates a `.asm-lsp.toml` file where you can specify your default assembler and instruction set.

---

## 4. Syntax Highlighting (Treesitter)

The following Treesitter parsers are configured for automatic installation:
- **Languages**: `c`, `cpp`, `rust`, `asm`, `bash`, `python`
- **Build systems**: `make`, `cmake`
- **Data & Configs**: `json`, `toml`, `yaml`
- **Documentation**: `markdown`, `markdown_inline`

To install or update parsers manually:
```vim
:TSInstall <language>
:TSUpdate
```
