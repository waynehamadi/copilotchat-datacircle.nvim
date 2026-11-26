-- Calls each function on the live API, as a script calls it (out of a chat), and checks its answer.
-- nvim -l tests/live.lua
vim.opt.rtp:prepend(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
local functions = require("copilotchat-datacircle").functions()

local failed = 0
local function call(name, input)
  local ok, out = pcall(functions[name].resolve, input)
  if not ok then return nil, out end
  return vim.json.decode(out[1].data)
end
local function check(label, ok)
  print((ok and "ok   " or "FAIL ") .. label)
  if not ok then failed = failed + 1 end
end

local apis = call("datacircle_list_apis", { query = "email" })
check("datacircle_list_apis", apis and apis.total > 0 and apis.apis[1].slug ~= nil)
local best = call("datacircle_best_plans", { slug = "email-finder", limit = 3 })
check("datacircle_best_plans", best and #best.plans == 3 and best.plans[1].rank == 1)
local plans = call("datacircle_search_plans", { query = "bright data", sort = "price", limit = 3 })
check("datacircle_search_plans", plans and plans.total > 0 and #plans.plans <= 3)
local provider = call("datacircle_provider", { slug = "Bright Data" })
check("datacircle_provider", provider and provider.total > 0 and provider.apis[1].api ~= nil)
local unknown = call("datacircle_best_plans", { slug = "no-such-api" })
check("an unknown slug gives the API's error", unknown and type(unknown.error) == "string")
local made_up = call("datacircle_list_apis", { provider = "bright-data" })
check("an argument it doesn't take gives an error", made_up and type(made_up.error) == "string")
local ok, down = pcall(require("copilotchat-datacircle").functions({ base_url = "http://127.0.0.1:9" }).datacircle_list_apis.resolve, {})
check("a failed call raises curl's error", not ok and type(down) == "string" and down:match("^datacircle:") ~= nil)

print(failed == 0 and "all passed" or (failed .. " failed"))
os.exit(failed == 0 and 0 or 1)
