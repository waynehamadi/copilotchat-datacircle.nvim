-- CopilotChat.nvim functions on Datacircle's open API: find the best GTM APIs. The API needs no key:
-- https://api.datacircle.dev/v1 (its spec: https://api.datacircle.dev/v1/openapi.json). More at https://datacircle.dev

local Client = require("copilotchat-datacircle.client")

local M = {}

M.BASE_URL = Client.BASE_URL
M.VERSION = Client.VERSION

local LIST_APIS_ABOUT =
  "Lists the GTM APIs on Datacircle's sheet (https://datacircle.dev). GTM means go-to-market. GTM APIs are the APIs sales and marketing teams use. Gives each API's slug, how many plans and providers it has and its best plan. Call it first to find an API's slug."
local BEST_PLANS_ABOUT =
  "Gives an API's plans best first by their score out of 100 on Datacircle's benchmark (https://datacircle.dev), each with its rank, provider, plan, $ per 1,000 calls and its page. perThousand is a plan's price of 1,000 items in dollars, pay the plan's whole price in its currency."
local SEARCH_PLANS_ABOUT =
  "Searches every plan on Datacircle's sheet (https://datacircle.dev), or one API's, by provider or plan name, sorted by score, provider or price. Gives how many were found and up to limit of them. perThousand is a plan's price of 1,000 items in dollars, pay the plan's whole price in its currency."
local PROVIDER_ABOUT =
  "Gives each API one provider sells and its rank on each on Datacircle's benchmark (https://datacircle.dev), with its best plan there, its best rank first. total is how many APIs it sells, ranked on how many of them it has a rank. For an API's best providers, call datacircle_best_plans."

-- Tells a model that sent a provider's name to an API's tool where a provider's plans are.
local FOR_PROVIDER = "A provider's plans: datacircle_search_plans with its name as query, like bright data, or datacircle_provider."
-- Tells a model that sent an API's slug to the provider's tool where an API's best providers are.
local FOR_API = "An API's best providers: datacircle_best_plans with the API's slug, like email-finder."

-- A plan holds about 90 keys (its terms of use, its aggregators...): these choose a plan, the rest is on its page.
local PLAN_KEYS = { "api", "rank", "provider", "plan", "score", "perThousand", "notFoundPerThousand", "billing", "pay", "currency",
  "units", "unit", "strengths", "latencyMs", "page", "pricingPage", "docs" }

local function brief(item, keys)
  local kept = vim.empty_dict()
  for _, key in ipairs(keys) do
    if item[key] ~= nil and item[key] ~= vim.NIL then kept[key] = item[key] end
  end
  return kept
end

local function objects(value)
  local list = {}
  if type(value) == "table" then
    for _, item in ipairs(value) do
      if type(item) == "table" then table.insert(list, item) end
    end
  end
  return list
end

local function brief_plans(plans)
  return vim.tbl_map(function(plan) return brief(plan, PLAN_KEYS) end, objects(plans))
end

-- An argument the model left out or sent as null.
local function given(value)
  if value == nil or value == vim.NIL then return nil end
  return value
end

local function text(value)
  value = given(value)
  return value ~= nil and vim.trim(tostring(value)) or ""
end

-- A number the model sent, a string of one read as one, its whole part kept.
local function number(value)
  value = tonumber(given(value))
  if value == nil or value ~= value then return nil end
  return value >= 0 and math.floor(value) or math.ceil(value)
end

-- A limit the model sent, within the API's bounds, or nil for the API's default.
local function bounded(value, high)
  local n = number(value)
  if n == nil or n < 1 then return nil end
  return math.min(n, high)
end

-- The API's rule for a slug: the name in lowercase letters and digits, the rest a hyphen.
function M.slugify(name)
  return (text(name):lower():gsub("[^a-z0-9]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

-- A placeholder a small model copies from a prompt's example, like <api-slug>, sent in place of a slug.
local function placeholder(value) return text(value):find("[<>{}]") ~= nil end

local function words_of(value)
  local words = {}
  for word in text(value):lower():gsub("%-", " "):gmatch("%S+") do
    table.insert(words, word)
  end
  return words
end

local function contains(haystack, needle) return haystack:find(needle, 1, true) ~= nil end

---@param opts table
---@param done fun(answer: table)
---@param fail fun(message: string)
local function list_apis(opts, input, done, fail)
  Client.get(opts, "/apis", {}, function(apis, err)
    if err then
      if err.status then return done({ error = err.message }) end
      return fail(err.message)
    end
    local words = words_of(input.query)
    local found = {}
    for order, api in ipairs(objects(apis)) do
      local name = (text(api.api) .. " " .. text(api.slug):gsub("%-", " ")):lower()
      local matched = 0
      for _, word in ipairs(words) do
        if contains(name, word) then matched = matched + 1 end
      end
      if matched > 0 or #words == 0 then table.insert(found, { order = order, matched = matched, api = api }) end
    end
    -- The most words matched first, the sheet's order within each.
    table.sort(found, function(a, b)
      if a.matched ~= b.matched then return a.matched > b.matched end
      return a.order < b.order
    end)
    local limit = bounded(input.limit, 200) or 20
    local kept = {}
    for i = 1, math.min(limit, #found) do
      table.insert(kept, brief(found[i].api, { "api", "slug", "plans", "providers", "best", "bestPage", "sheetPage" }))
    end
    local answer = { total = #found, apis = kept }
    if #words == 0 or (#found > 0 and found[1].matched == #words) then return done(answer) end
    answer.note = string.format(
      "No API's name holds every word of %s. A provider's plans: datacircle_search_plans with its name as query, or datacircle_provider.",
      vim.json.encode(text(input.query))
    )
    -- A provider's name sent as an API's, like Bright Data, whose "data" a few APIs' names hold: the provider, in place of them.
    local slug = M.slugify(input.query)
    Client.get(opts, "/providers/" .. slug, {}, function(seller)
      if type(seller) == "table" and type(seller.provider) == "string" then
        answer = {
          total = 0,
          apis = {},
          note = string.format("%s is a provider, not an API: datacircle_provider with slug %s gives the %d APIs it sells and its rank on each.",
            seller.provider, slug, #objects(seller.apis)),
        }
      end
      done(answer)
    end)
  end)
end

local function best_plans(opts, input, done, fail)
  if placeholder(input.slug) then
    return done({
      error = vim.json.encode(text(input.slug))
        .. " is a placeholder. Give the API's own slug, like email-finder: datacircle_list_apis gives every slug.",
    })
  end
  local api = M.slugify(input.slug)
  if api == "" then
    return done({ error = "Give an API's slug, like email-finder: datacircle_list_apis gives every slug. " .. FOR_PROVIDER })
  end
  local limit = bounded(input.limit, 50)
  local function best(slug, then_)
    Client.get(opts, "/apis/" .. slug .. "/best", { limit = limit }, function(answer, err)
      if answer then answer.plans = brief_plans(answer.plans) end
      then_(answer, err)
    end)
  end
  best(api, function(answer, err)
    if answer then return done(answer) end
    if not err.status then return fail(err.message) end
    if err.status ~= 404 then return done({ error = err.message }) end
    local unknown = { error = err.message .. ". datacircle_list_apis gives every API's slug. " .. FOR_PROVIDER }
    -- The slug with "api" after it, like serp-api, as the sheet's address reads (/serp-api-pricing): the API's own.
    local bare = api:gsub("%-api%-pricing$", ""):gsub("%-api$", "")
    if bare == api or bare == "" then return done(unknown) end
    best(bare, function(again)
      if not again then return done(unknown) end
      again.note = string.format("No API has the slug %s: these are %s's plans.", api, bare)
      done(again)
    end)
  end)
end

local function search_plans(opts, input, done, fail)
  local sort = text(input.sort)
  local offset = number(input.offset)
  local function search(api, query, then_)
    Client.get(opts, "/plans", {
      api = vim.trim(api),
      query = vim.trim(query),
      sort = sort ~= "" and sort or nil,
      limit = bounded(input.limit, 50),
      offset = offset and offset > 0 and offset or nil,
    }, then_)
  end
  local api, query, notes = text(input.api), text(input.query), {}
  local function finish(answer)
    answer.plans = brief_plans(answer.plans)
    if #notes > 0 then answer.note = table.concat(notes, " ") end
    done(answer)
  end
  local function found(answer)
    if answer.total ~= 0 or not contains(query, "-") then return finish(answer) end
    -- A slug sent as a name, like bright-data, which no name holds: its words, like bright data. A name with a hyphen,
    -- like A-Leads, is found as it is first.
    local words = table.concat(words_of(query), " ")
    search(api, words, function(again)
      if again then
        table.insert(notes, string.format("No provider's or plan's name holds %s: these are the plans whose name holds %s.",
          vim.json.encode(query), vim.json.encode(words)))
        return finish(again)
      end
      finish(answer)
    end)
  end
  search(api, query, function(answer, err)
    if answer then return found(answer) end
    if not err.status then return fail(err.message) end
    if not (err.status == 400 and contains(err.message, "api must be") and query == "") then return done({ error = err.message }) end
    -- A provider's name sent as the API: the plans whose provider or plan name holds it.
    api, query = "", api
    search(api, query, function(again, err2)
      if not again then
        if err2.status then return done({ error = err2.message }) end
        return fail(err2.message)
      end
      table.insert(notes, string.format("No API is named %s: these are the plans whose provider or plan name holds it.",
        vim.json.encode(text(input.api))))
      found(again)
    end)
  end)
end

-- A provider's best plan on an API: its lowest rank, the first when none has a rank.
local function best_plan(plans)
  local best
  for _, plan in ipairs(plans) do
    if type(plan.rank) == "number" and (best == nil or plan.rank < best.rank) then best = plan end
  end
  return best or plans[1]
end

local function provider(opts, input, done, fail)
  if placeholder(input.slug) then
    return done({
      error = vim.json.encode(text(input.slug)) .. " is a placeholder. Give the provider's own slug or name, like bright-data or Bright Data.",
    })
  end
  local slug = M.slugify(input.slug)
  if slug == "" then return done({ error = "Give a provider's slug or name, like bright-data or Bright Data" }) end
  Client.get(opts, "/providers/" .. slug, {}, function(answer, err)
    if err then
      if not err.status then return fail(err.message) end
      -- An API's slug sent as a provider's, like email-finder: the API's words, and where an API's best providers are.
      if err.status == 404 then return done({ error = err.message .. ". " .. FOR_API }) end
      return done({ error = err.message })
    end
    local apis, ranked = {}, 0
    for _, entry in ipairs(objects(answer.apis)) do
      local plans = objects(entry.plans)
      local kept = brief(entry, { "api", "slug", "rank", "bestPage" })
      kept.plans = #plans
      local best = best_plan(plans)
      if best then kept.best = brief(best, { "plan", "score", "perThousand", "page" }) end
      if type(kept.rank) == "number" then ranked = ranked + 1 end
      table.insert(apis, kept)
    end
    -- Its best rank first, the APIs where it has none last, in the API's order.
    for i, api in ipairs(apis) do
      api._order = i
    end
    table.sort(apis, function(a, b)
      local ra = type(a.rank) == "number" and a.rank or math.huge
      local rb = type(b.rank) == "number" and b.rank or math.huge
      if ra ~= rb then return ra < rb end
      return a._order < b._order
    end)
    for _, api in ipairs(apis) do
      api._order = nil
    end
    answer.apis, answer.total, answer.ranked = apis, #apis, ranked
    done(answer)
  end)
end

-- Runs one call and gives its answer as JSON text, or nil and why it failed. In CopilotChat's own run (a coroutine of
-- plenary.async), Neovim goes on while the API answers; called from a script, it waits for the answer.
local function await(run, opts, input)
  local thread, main = coroutine.running()
  if thread and not main then
    return require("plenary.async").wrap(function(callback)
      run(opts, input, function(answer) callback(vim.json.encode(answer), nil) end, function(message) callback(nil, message) end)
    end, 1)()
  end
  local result, failure, finished = nil, nil, false
  run(opts, input, function(answer) finished, result = true, vim.json.encode(answer) end,
    function(message) finished, failure = true, message end)
  vim.wait(((opts.timeout or 30) + 95) * 1000, function() return finished end, 20)
  if not finished then return nil, "datacircle: no answer in time" end
  return result, failure
end

-- An argument the model made up, like provider sent to datacircle_list_apis, which would give an answer to another question:
-- an error naming the ones the function takes, so the model calls again. One sent as null is left out.
local function unknown_arguments(name, input, schema)
  local unknown = {}
  for key, value in pairs(input) do
    if given(value) ~= nil and schema.properties[key] == nil then table.insert(unknown, tostring(key)) end
  end
  if #unknown == 0 then return nil end
  table.sort(unknown)
  local known = vim.tbl_keys(schema.properties)
  table.sort(known)
  local answer = string.format("%s has no argument %s. It takes %s.", name, table.concat(unknown, ", "), table.concat(known, ", "))
  if vim.tbl_contains(unknown, "provider") then answer = answer .. " " .. FOR_PROVIDER end
  return { error = answer }
end

-- One function's resolve: the answer as the text CopilotChat gives the model (a tool call's result, or in place of
-- #name:input in a prompt); a failed call raised as its error, which CopilotChat gives the model as the result. No uri:
-- CopilotChat 4.7 would keep a resource with one in every later message of the chat.
local function resolver(name, run, opts, schema)
  return function(input)
    input = type(input) == "table" and input or {}
    local result, failure
    local unknown = unknown_arguments(name, input, schema)
    if unknown then
      result = vim.json.encode(unknown)
    else
      result, failure = await(run, opts, input)
    end
    if failure then error(failure, 0) end
    return { { mimetype = "application/json", data = result } }
  end
end

local SCHEMAS = {
  datacircle_list_apis = {
    type = "object",
    properties = {
      query = {
        type = "string",
        description = "Words of the API's name or slug, like email or linkedin profile: the APIs that hold the most of them come first. Left out, the sheet's order",
      },
      limit = {
        type = "integer",
        description = "How many APIs to give, 1 to 200. 20 when left out",
        minimum = 1,
        maximum = 200,
      },
    },
  },
  datacircle_best_plans = {
    type = "object",
    required = { "slug" },
    properties = {
      slug = {
        type = "string",
        description = "The API's slug, like email-finder or linkedin-profile, as datacircle_list_apis gives it",
      },
      limit = { type = "integer", description = "How many plans to give, 1 to 50. 10 when left out", minimum = 1, maximum = 50 },
    },
  },
  datacircle_search_plans = {
    type = "object",
    properties = {
      api = {
        type = "string",
        description = "Only this API's plans: its name or slug, like email-finder. A provider's name goes in query, never here. Left out, every API",
      },
      query = {
        type = "string",
        description = "Words that must all appear in the provider's or plan's name, like bright data. Left out, every plan",
      },
      sort = {
        type = "string",
        description = "score (best first, the default), provider (A to Z) or price ($ per 1,000, lowest first)",
        enum = { "score", "provider", "price" },
      },
      limit = { type = "integer", description = "How many plans to give, 1 to 50. 10 when left out", minimum = 1, maximum = 50 },
      offset = { type = "integer", description = "How many found plans to skip first. 0 when left out", minimum = 0 },
    },
  },
  datacircle_provider = {
    type = "object",
    required = { "slug" },
    properties = {
      slug = {
        type = "string",
        description = "The provider's slug, like bright-data, or its name, like Bright Data: the name is made a slug",
      },
    },
  },
}

local ABOUT = {
  datacircle_list_apis = LIST_APIS_ABOUT,
  datacircle_best_plans = BEST_PLANS_ABOUT,
  datacircle_search_plans = SEARCH_PLANS_ABOUT,
  datacircle_provider = PROVIDER_ABOUT,
}

-- Each function's URI, which lets a prompt hold #name:input: the answer takes its place in the message sent.
local URIS = {
  datacircle_list_apis = "datacircle://apis/{query}",
  datacircle_best_plans = "datacircle://best/{slug}",
  datacircle_search_plans = "datacircle://plans/{api}",
  datacircle_provider = "datacircle://providers/{slug}",
}

local RUNS = {
  datacircle_list_apis = function(opts, input, done, fail)
    -- #datacircle_list_apis:email in a prompt: CopilotChat gives the word to limit, its first property by name.
    if given(input.query) == nil and given(input.limit) ~= nil and number(input.limit) == nil then
      input = { query = input.limit }
    end
    list_apis(opts, input, done, fail)
  end,
  datacircle_best_plans = best_plans,
  datacircle_search_plans = search_plans,
  datacircle_provider = provider,
}

---The four functions, for CopilotChat's `functions`, in a group the model is given by `@datacircle` in a prompt:
---`functions = require("copilotchat-datacircle").functions()`.
---@param opts? { base_url?: string, timeout?: integer, group?: string } base_url: the API's address (https://api.datacircle.dev/v1); timeout: seconds a call may take (30); group: the functions' group ("datacircle")
---@return table<string, CopilotChat.config.functions.Function>
function M.functions(opts)
  opts = opts or {}
  local functions = {}
  for name, schema in pairs(SCHEMAS) do
    functions[name] = {
      group = opts.group or "datacircle",
      uri = URIS[name],
      description = ABOUT[name],
      schema = vim.deepcopy(schema),
      resolve = resolver(name, RUNS[name], opts, schema),
    }
  end
  return functions
end

return M
