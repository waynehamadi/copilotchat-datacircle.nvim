# Datacircle functions for CopilotChat.nvim

Find the best GTM APIs. We benchmark all the GTM APIs and we put the results on our website.

Our website: https://datacircle.dev

This plugin gives [CopilotChat.nvim](https://github.com/CopilotC-Nvim/CopilotChat.nvim) four functions that call Datacircle's open API, https://api.datacircle.dev/v1. They are in the `datacircle` group: write `@datacircle` in your prompt, and the model calls them when you ask about GTM APIs. You need no key and no account.

| Function | What the function gives | Call |
| --- | --- | --- |
| `datacircle_list_apis` | Every GTM API on Datacircle, with the API's slug, number of plans, number of providers and best plan | `GET /apis` |
| `datacircle_best_plans` | One API's plans, sorted by score out of 100, best first. Each plan comes with a rank and a price per 1,000 calls | `GET /apis/{slug}/best` |
| `datacircle_search_plans` | Plans that match a provider or plan name, on all APIs or on one API. You can sort them by score, provider or price | `GET /plans` |
| `datacircle_provider` | The APIs a provider sells, and the provider's rank on each API | `GET /providers/{slug}` |

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim), add the plugin to CopilotChat's dependencies and the functions to its `functions`:

```lua
{
  "CopilotC-Nvim/CopilotChat.nvim",
  dependencies = {
    { "nvim-lua/plenary.nvim", branch = "master" },
    "waynehamadi/copilotchat-datacircle.nvim",
  },
  opts = function()
    return {
      -- your other options
      functions = require("copilotchat-datacircle").functions(),
    }
  end,
}
```

With another plugin manager, install `waynehamadi/copilotchat-datacircle.nvim` and set `functions` the same way in `require("CopilotChat").setup({...})`. CopilotChat keeps its own functions and adds these four.

It needs `curl`, which CopilotChat needs too. It works with CopilotChat.nvim 4.7 and its main branch, and with any provider whose models can call tools.

## Ask with @datacircle

Write `@datacircle` in your prompt, for example:

- @datacircle Which email finder API is best, and what does its best plan cost per 1,000 emails?
- @datacircle On which APIs does Bright Data rank best?
- @datacircle Give me the 3 cheapest plans of the email-finder API.

The model asks to call the functions it needs. CopilotChat puts each call in your prompt as a `#name:id` line. Send the prompt to run them, and the model answers with the plans, their scores and their prices.

The functions only read Datacircle's API. To let CopilotChat run them without asking you, trust their group (CopilotChat's main branch):

```lua
trusted_tools = "datacircle",
```

## Put an answer in your prompt

Each function also works with `#` in a prompt. Its answer takes the place of the `#` part in the message you send:

```markdown
#datacircle_best_plans:email-finder
#datacircle_provider:bright-data
#datacircle_search_plans:email-finder
#datacircle_list_apis:email
```

`#datacircle_best_plans:email-finder;;3` gives only the 3 best plans.

## Options

`functions()` takes three options: `base_url`, the API's address (https://api.datacircle.dev/v1 when left out), `timeout`, the seconds a call may take (30 when left out), and `group`, the group's name (`datacircle` when left out).

To give the model only some of the functions, remove the others:

```lua
local functions = require("copilotchat-datacircle").functions()
functions.datacircle_provider = nil
```

## Make each call yourself

Each function's `resolve` runs without the chat too. It waits and returns the answer as JSON text:

```lua
local functions = require("copilotchat-datacircle").functions()
print(functions.datacircle_best_plans.resolve({ slug = "email-finder", limit = 3 })[1].data)
```

## What the model reads

Each function gives the model a JSON object as text. Each plan comes with a rank, provider, plan, score, price per 1,000 (`perThousand`, in dollars) and a page on datacircle.dev. That page lists every field.

When the API gives no data, for example for an unknown slug, the function returns `{"error": "..."}` with the API's message and the function that has the data. It does the same for an argument it doesn't take. The model can then call again.

Each call runs `curl` in the background, so Neovim never waits for the API. If the network fails, the function fails with curl's message, and the model reads it. The API takes 60 calls a minute from one address. After a 429 answer, the call waits once, as long as the API asks, and tries again.

## Test

`tests/live.lua` calls each function on the live API:

```bash
nvim -l tests/live.lua
```

## License

MIT. The API's data is under CC BY 4.0: https://datacircle.dev
