if not require("features").plugins.lsp then return {} end

return {
  {
    "neovim/nvim-lspconfig",
    -- No build patch: the old one fixed client.request dot-calls in lspconfig's
    -- legacy lua/lspconfig/configs/{pyright,rust_analyzer}.lua, but neither is
    -- used through lspconfig any more (rustaceanvim owns rust-analyzer, and
    -- pyright is excluded below in favour of basedpyright). vim.lsp.config reads
    -- lspconfig's lsp/*.lua files instead, which need no patching.
    dependencies = {
      "saghen/blink.cmp",
      {
        -- mason moved from williamboman/ to the mason-org GitHub org.
        "mason-org/mason.nvim",
        dependencies = { "mason-org/mason-lspconfig.nvim" },
      },
    },
    config = function()
      vim.lsp.log.set_level("off")

      require("mason").setup({
        registries = {
          "github:mason-org/mason-registry",
          "github:Crashdummyy/mason-registry",
        },
        ui = {
          icons = {
            package_installed = "",
            package_pending = "",
            package_uninstalled = "",
          },
        },
      })

      -- Exclude rust_analyzer: rustaceanvim owns that LSP client.
      -- Without this, mason-lspconfig auto-enables rust_analyzer and you get two instances.
      -- pyright/jedi are excluded too: basedpyright replaced them (see below), but a
      -- leftover Mason install would otherwise be auto-started and double up on Python
      -- diagnostics/hover. Safe to drop these once you `:MasonUninstall` them.
      require("mason-lspconfig").setup({
        automatic_enable = {
          exclude = { "rust_analyzer", "pyright", "jedi_language_server" },
        },
      })

      -- No capabilities here: blink.cmp (1.x, nvim 0.11+) merges its completion
      -- capabilities into vim.lsp.config("*") itself (blink.cmp/plugin/blink-cmp.lua),
      -- so every server configured with vim.lsp.config gets them automatically.

      -- ── basedpyright ───────────────────────────────────────────────────────
      -- Primary Python LSP: type checking, completions, go-to-def, hover.
      -- basedpyright is the maintained community fork of pyright — same engine,
      -- but ships the inlay-hint / type-inference features pyright gates behind
      -- the proprietary Pylance. It reads settings under `basedpyright.analysis`.
      -- Install with `:MasonInstall basedpyright`. Replaces the old pyright +
      -- jedi_language_server pairing (jedi was redundant with pyright's completions).
      vim.lsp.config.basedpyright = {
        on_attach = function(client, bufnr)
          -- Enable inlay hints per-buffer (mirrors the Rust setup)
          vim.lsp.inlay_hint.enable(true, { bufnr = bufnr })
        end,
        settings = {
          basedpyright = {
            analysis = {
              -- "basic" catches most real errors without being noisy (basedpyright
              -- defaults to the stricter "recommended", so set this explicitly)
              typeCheckingMode = "basic",
              -- Auto-search for installed packages
              autoSearchPaths = true,
              useLibraryCodeForTypes = true,
              -- Inlay hints (basedpyright's keys differ from pyright/Pylance)
              inlayHints = {
                variableTypes = true,      -- `x: int` after let-style assignments
                functionReturnTypes = true,-- `-> str` after function defs
                callArgumentNames = true,  -- `foo(x=1)` call-site parameter labels
                genericTypes = false,      -- off: noisy in generic call sites
              },
            },
          },
        },
      }

      -- ── Ruff ───────────────────────────────────────────────────────────────
      -- Fast linter + formatter, via ruff's built-in `ruff server` (installed
      -- through Mason: `:MasonInstall ruff`). No settings block: the server finds
      -- pyproject.toml / ruff.toml itself. The old `format.args` / `lint.args` /
      -- `organize_imports` keys belonged to the retired ruff-lsp and were silently
      -- ignored by `ruff server`.
      vim.lsp.config.ruff = {
        on_attach = function(client, bufnr)
          -- basedpyright gives the real hover (types + docs); ruff's hover only
          -- explains noqa codes, and two hover providers means two answers on K.
          client.server_capabilities.hoverProvider = false

          -- Use client:supports_method (colon) — dot-call is deprecated in nvim 0.12
          if client:supports_method("textDocument/formatting") then
            -- Guard with a named group so reattach doesn't register duplicates
            local group = vim.api.nvim_create_augroup(
              "RuffFormatOnSave_" .. bufnr, { clear = true }
            )
            vim.api.nvim_create_autocmd("BufWritePre", {
              group = group,
              buffer = bufnr,
              callback = function()
                -- id = ruff's client only, so no other attached server can
                -- ever be picked as the formatter for Python.
                vim.lsp.buf.format({ bufnr = bufnr, id = client.id })
              end,
            })
          end
        end,
      }

      -- ── TypeScript ─────────────────────────────────────────────────────────
      -- C# is handled by seblyng/roslyn.nvim in csharp.lua (parallels rustaceanvim).
      vim.lsp.config.ts_ls = {}

      -- Enable all servers; LSP simply won't start for servers that aren't installed
      vim.lsp.enable({ "basedpyright", "ruff", "ts_ls" })

      -- ── Diagnostics ────────────────────────────────────────────────────────
      vim.diagnostic.config({
        virtual_text = false,
        signs = true,
        underline = true,
        update_in_insert = false,
        severity_sort = true,
      })

      local function set_diagnostic_underline_colors()
        vim.api.nvim_set_hl(0, "DiagnosticUnderlineError", { underline = true, sp = "#e67e80" })
        vim.api.nvim_set_hl(0, "DiagnosticUnderlineWarn",  { underline = true, sp = "#dbbc7f" })
        vim.api.nvim_set_hl(0, "DiagnosticUnderlineInfo",  { underline = true, sp = "#7fbbb3" })
        vim.api.nvim_set_hl(0, "DiagnosticUnderlineHint",  { underline = true, sp = "#a7c080" })
      end
      set_diagnostic_underline_colors()
      vim.api.nvim_create_autocmd("ColorScheme", { callback = set_diagnostic_underline_colors })

      -- ── Global LSP keymaps ─────────────────────────────────────────────────
      -- (Rust gets its own overrides in rust.lua on_attach, e.g. K → hover actions)
      --
      -- Most LSP keys are Neovim's own defaults (0.11+), so they aren't set here:
      --   grn rename   gra code action   grr references   gri implementation
      --   grt type definition   grx run codelens   gO document symbols
      --   K hover   <C-s> signature help (insert mode)
      -- The old custom maps fought those defaults. A plain `gr` made every `gr`
      -- press wait 'timeoutlen' to rule out grn/gra/..., and gi / gt / gw
      -- replaced built-ins (resume insert, next tab page, format keeping cursor).
      local opts = { noremap = true, silent = true }
      vim.keymap.set("n", "gd", vim.lsp.buf.definition, opts)
      vim.keymap.set("n", "gD", vim.lsp.buf.declaration, opts)
      vim.keymap.set("n", "gW", vim.lsp.buf.workspace_symbol, opts)
      vim.keymap.set("n", "K", function() vim.lsp.buf.hover() end, opts)

      -- ── Auto-open Trouble panels ─────────────────────────────────────────────
      -- Open the diagnostics/symbols panels when an LSP attaches, but only if a
      -- window for that mode isn't already visible. We check the actual windows
      -- (trouble tags each with vim.w[win].trouble.mode) rather than trouble's own
      -- is_open(): edgy's window management desyncs trouble's internal view tracking,
      -- so trouble thinks nothing is open and spawns a duplicate panel for every new
      -- file. Scanning the real windows is the authoritative guard.
      local function trouble_mode_visible(mode)
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
          local t = vim.w[win].trouble
          if t and t.mode == mode then
            return true
          end
        end
        return false
      end
      local layout = require("features").layout
      if layout.auto_open_panels then
        vim.api.nvim_create_autocmd("LspAttach", {
          callback = function()
            if layout.diagnostics and not trouble_mode_visible("diagnostics") then
              vim.cmd("Trouble diagnostics focus=false")
            end
            if layout.symbols and not trouble_mode_visible("symbols") then
              vim.cmd("Trouble symbols focus=false")
            end
          end,
        })
      end
    end,
  },
}
