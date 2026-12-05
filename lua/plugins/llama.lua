if not require("features").plugins.llama then return {} end

-- Local fill-in-the-middle (FIM) code completion, served by llama.cpp.
--
-- This is a *client only*: it POSTs the text around the cursor to a
-- `llama-server` running locally and renders the returned continuation as
-- virtual text. Nothing works until a FIM-capable server is up:
--
--   ~/.llama-app/llama serve \
--     -m ~/.ollama/models/blobs/sha256-60e05f21000714...bfc2463 \
--     --port 8012 -c 8192 --host 127.0.0.1 -np 1
--
-- `-np 1` is not incidental. The server defaults to 4 slots and picks one per
-- request, so consecutive FIM calls land on different slots and each re-reads
-- the whole prefix from scratch (~1.6s). Pinned to a single slot the KV cache
-- survives between keystrokes and prompt eval drops to just the token you
-- typed — measured here at 36 tokens re-read vs 1.
--
-- No separate llama.cpp install: `~/.llama-app/llama serve` (shipped inside
-- Llama.app) IS llama-server — same `-m`/`--port`/`--fim-*` flags. There is no
-- `llama-server` on PATH, which is only a naming difference, not a missing tool.
--
-- The blob is the qwen2.5-coder:7b Q4_K_M GGUF already pulled by Ollama, so
-- there's nothing to download. (`ollama list` shows it with the `insert`
-- capability — Ollama's name for FIM — and its modelfile template contains the
-- <|fim_prefix|>/<|fim_suffix|>/<|fim_middle|> tokens that make /infill work.)
--
-- Passing `-m` is what puts the server in SINGLE-model mode. That matters: see
-- reason 2 below.
--
-- IMPORTANT — this must be its own SERVER INSTANCE, separate from the one
-- Llama.app runs on :9931. Same binary, different invocation. Two reasons,
-- both verified by probing :9931 directly:
--
--   1. Gemma 4 cannot do FIM at all. /infill on gemma-4-E2B-it answers
--      501 "Infill is not supported by this model: prefix token is missing.
--      suffix token is missing. middle token is missing." FIM needs a model
--      trained with <|fim_prefix|>/<|fim_suffix|>/<|fim_middle|> tokens;
--      Gemma 4 instruct ships without them. No config can work around this.
--   2. Llama.app runs llama-server in multi-model router mode, which requires
--      a "model" field on every request. llama.nvim never sends one (see
--      fim.lua's request_body), so the router answers 400 before the model is
--      even consulted.
--
-- Leave :9931 to Llama.app for chat; this port is only for completion.
--
-- When the server is down the plugin just stays silent — it does not error on
-- every keystroke — so it's safe to leave this enabled and start the server
-- only when you want completions.
return {
  {
    "georg3tom/llama.nvim", -- Lua port of ggml-org/llama.vim
    -- VeryLazy rather than InsertEnter: the keymaps below are created inside
    -- setup(), and loading on InsertEnter installs them a beat too late for
    -- the keystroke that triggered the load.
    event = "VeryLazy",
    cmd = { "LlamaEnable", "LlamaDisable", "LlamaToggle", "LlamaInfo" },
    keys = {
      { "<leader>ll", "<cmd>LlamaToggle<CR>", desc = "Toggle llama FIM completion" },
      { "<leader>li", "<cmd>LlamaInfo<CR>", desc = "Llama info / logs" },
    },
    config = function()
      require("llama").setup({
        -- Dedicated single-model FIM server (see the header). Not :9931.
        endpoint = "127.0.0.1:8012/infill",

        -- Context window sent with each request. These are lines, not tokens.
        -- Bigger prefix = better suggestions but slower round-trips; 256/64 is
        -- upstream's default and is already generous for a 3B model.
        n_prefix = 256,
        n_suffix = 64,
        n_predict = 128,

        -- Fire automatically as you type (debounced by the plugin). Set false
        -- to make completion strictly opt-in via keymap_trigger below.
        auto_fim = true,
        max_cache_keys = 250,

        -- Server-side deadlines, raised well above the plugin's 500/1000
        -- defaults. Those defaults assume upstream's 3B model; this 7B needs
        -- more. Measured on this box, prompt eval runs 1600-2000ms for a
        -- ~300 token prefix, so at 500ms the server was hitting the deadline
        -- and bailing out with "eval time = 0.00 ms / 1 tokens" — a response
        -- containing no completion at all. Generation is ~44ms/token, so
        -- 2000ms of predict budget is roughly 45 tokens of suggestion.
        -- Lower these if suggestions feel laggy; raise if they arrive empty.
        t_max_prompt_ms = 3000,
        t_max_predict_ms = 2000,

        -- Keymaps are deliberately NOT the upstream defaults. Upstream binds
        -- <Tab>/<S-Tab>/<C-F>/<C-B>, all four of which blink.cmp already owns
        -- in insert mode (menu navigation + doc scrolling, see cmp.lua).
        -- Letting llama grab them makes Tab ambiguous whenever both a
        -- completion menu and a FIM suggestion are live. These four are free
        -- in insert mode instead — <C-l>/<C-j> are only mapped for window
        -- movement in normal/terminal mode, and <C-k> is released from blink
        -- in cmp.lua (signature help is noice's job, so blink never used it).
        keymap_trigger = "<C-g>", -- request a suggestion now
        keymap_accept_full = "<C-l>",
        keymap_accept_line = "<C-j>",
        keymap_accept_word = "<C-k>",
      })
    end,
  },
}
