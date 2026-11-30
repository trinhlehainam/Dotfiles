# Project settings

These settings use Neovim 0.12 or later. Create the files your project needs.

| File | Configure |
| --- | --- |
| `.vscode/settings.json` | LSP settings, filetypes, indentation, format on save |
| `.nvim/tooling.json` | Formatters, linters, arguments, save behavior |
| `.vscode/launch.json` | Debugging with nvim-dap |

For each file, editor and tooling settings come from the nearest enclosing directory with `.git`, `.jj`, `.nvim`, or `.vscode`. All markers have equal priority. Nested projects use their own settings without inheriting parent settings.

Servers configured by the language registry load LSP settings from the client root at startup. Rust and PowerShell use their plugins' settings handling. [Language tooling](language-tooling.md#implementation-notes)

codesettings.nvim passes through keys covered by its schema for that server name. A server without a matching schema needs native Neovim LSP configuration. [codesettings.nvim settings loader](https://github.com/mrjones2014/codesettings.nvim#usage)

## Editor settings

Create `.vscode/settings.json`. The codesettings.nvim JSONC reader accepts comments inside the object and trailing commas in lists and objects. Place closing comments before the final `}`.

```jsonc
{
  "files.associations": {
    "**/*.blade.php": "blade",
    "*.{inc,phtml}": "php"
  },
  "[php]": {
    "editor.insertSpaces": true,
    "editor.tabSize": 4,
    "editor.detectIndentation": false,
    "editor.formatOnSave": true
  }
}
```

The four `editor.*` options shown above must be inside a language block such as `[php]`; top-level defaults are not supported.

- Use Neovim filetype names, which may differ from VS Code language names. Check the current file with `:set filetype?`.
- Use `[html][php]` to share settings across languages. For a compound filetype such as `html.php`, settings apply in order: `html`, `php`, then `html.php`.
- When a language appears in both a shared block and its own block, the single-language value wins for each setting. Overlapping shared blocks are applied in lexical order. [VS Code language-specific settings](https://code.visualstudio.com/docs/configure/settings#_multiple-languagespecific-editor-settings)
- Set `editor.tabSize` to an integer from 1 to 9999. Invalid values produce a warning and are ignored.
- An explicit `editor.insertSpaces` sets `expandtab`. An explicit `editor.tabSize` sets `tabstop`, `shiftwidth`, and `softtabstop`. Other indent options keep their effective values, including EditorConfig values.
- In standalone Neovim, guess-indent detects indentation when reading a file or first saving a new one. Set `editor.detectIndentation` to `false` to use filetype defaults and active EditorConfig properties before applying explicit project values.
- Neovim reapplies project-owned indentation after opening, renaming, and saving a file. A modeline or manual `:setlocal` change to one of those options can be overwritten.

### File associations

Use `files.associations` to assign filetypes by filename or path. Patterns support `*`, `**`, `?`, braces, and character classes.

- Filetype names accept ASCII letters, digits, hyphens and underscores, with dots separating compound filetypes. An invalid value skips that association and leaves other matches and native detection available.
- Matching is case-sensitive. Patterns without `/` match the filename. Patterns with `/` match the path relative to the project root.
- Exact filenames win over other glob patterns, which win over simple `*.ext` rules. Ties within each group favor longer patterns, then descending lexical order.
- Opening or renaming a file applies its project's association. Snacks large-file protection takes precedence. Removing an association restores native detection.

## Formatter and linter settings

Neovim automatically uses the tools and arguments in `.nvim/tooling.json`, including on save. Use this file in repositories whose tooling configuration you trust.

Use standard JSON for this file.

```json
{
  "defaults": {
    "format_on_save": true,
    "lint_on_save": true
  },
  "filetypes": {
    "php": {
      "formatters": ["php_cs_fixer"],
      "linters": ["phpstan"],
      "format_on_save": false
    }
  },
  "formatters": {
    "php_cs_fixer": { "args_append": ["--using-cache=no"] }
  },
  "linters": {
    "phpstan": { "args_append": ["--memory-limit=1G"] }
  }
}
```

This example disables formatting on save for PHP while keeping linting on save enabled.

- Use Conform formatter names and nvim-lint linter names. Install their executables separately. Neovim skips unknown project linter names and reports them once per reload.
- Tool lists add to globally configured tools. An empty list does not disable them.
- Use `args` to replace arguments or `args_append` to add arguments. Each argument must be a nonempty string. Neovim ignores the entire argument list if any entry is invalid. Global formatter definitions and inheritance are preserved.
- `filetypes` values override `defaults`. For a compound filetype such as `html.php`, settings apply in order: `html`, `php`, then `html.php`.
- A tooling `format_on_save` value overrides the editor's `editor.formatOnSave`. A tooling `lint_on_save` value overrides language defaults, but `:LintDisable` still disables automatic linting.

## Apply settings changes

After editing `.vscode/settings.json` or `.nvim/tooling.json`, run:

```vim
:ProjectSettingsReload
```

The command refreshes loaded buffers across projects and clears cached settings and tool overrides. Removing an indentation override restores the filetype default and any active EditorConfig value for that option. A manually selected filetype is kept when no project association applies.

Use `:lsp restart` in the affected buffer to apply changed LSP settings. Each client reads its own workspace settings and expands `${workspaceFolder}` against its root. When only workspace folders are configured, Neovim uses the first folder if it has a local file URI. Single-file clients with neither a root nor a workspace folder keep their server defaults, including when the foreground buffer belongs to a project. Debug profiles reload separately when a new session starts.

The codesettings.nvim `lua_ls` and `jsonls` integrations push settings again when a buffer attaches, and send them to every running client with that server name. When two open workspaces use the same server, that push carries the settings of the workspace whose buffer attached.

## Check the effective settings

- Run `:setlocal filetype? expandtab? tabstop? shiftwidth? softtabstop?` in the affected buffer.
- Run `:ConformInfo` to see the formatters Conform resolved for that buffer. Use `:messages` to read project-setting warnings.
- Run `:Codesettings show` to inspect active LSP client settings after a restart.
- After changing the loader or updating its plugins, run `make test` from the shared Neovim source directory. [Test setup](../tests/README.md)

## PHP debugging

The PHP debug adapter is already configured through Mason. Create `.vscode/launch.json` in your workspace using standard JSON:

```json
{
  "version": "0.2.0",
  "configurations": [
    {
      "type": "php",
      "request": "launch",
      "name": "Listen for Xdebug",
      "port": 9000,
      "pathMappings": {
        "/var/www/app": "${workspaceFolder}"
      }
    }
  ]
}
```

To use the example:

1. Replace `/var/www/app` with the source path on the server. The value is the matching local directory; use `${workspaceFolder}/src` if your source lives in a `src` subdirectory.
2. Match `port` to your Xdebug configuration; use `9003` if Xdebug is configured to connect to that port.
3. Start Neovim from the workspace root, or run `:tcd /path/to/workspace`.
4. Open a PHP file, press F5, and choose `Listen for Xdebug` if prompted.

Both `.vscode/launch.json` discovery and `${workspaceFolder}` use Neovim's current directory, independently of the editor settings root. nvim-dap reads the file when starting a new session; no custom Lua loader, codesettings integration, or `:ProjectSettingsReload` is needed.

For more options, see the [nvim-dap documentation](https://github.com/mfussenegger/nvim-dap/blob/master/doc/dap.txt) and [PHP adapter settings](https://github.com/xdebug/vscode-php-debug#supported-launchjson-settings).
