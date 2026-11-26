-- The calls to Datacircle's open API: https://api.datacircle.dev/v1 (its spec: https://api.datacircle.dev/v1/openapi.json).
-- Each call runs curl in the background, so the editor never waits on it.

local M = {}

M.BASE_URL = "https://api.datacircle.dev/v1"
M.VERSION = "0.1.0"

-- What curl sends to the API: the path, its query, the time it may take.
local function encode(value)
  return (tostring(value):gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", string.byte(c)) end))
end

---@param query table<string, string|number|nil>
local function search(query)
  local keys = vim.tbl_keys(query)
  table.sort(keys)
  local parts = {}
  for _, key in ipairs(keys) do
    local value = query[key]
    if value ~= nil and value ~= "" then table.insert(parts, key .. "=" .. encode(value)) end
  end
  return #parts > 0 and ("?" .. table.concat(parts, "&")) or ""
end

---Calls one path and gives its JSON to `done(answer)`, or `done(nil, err)`: `err.status` is the API's 4xx, `err.message` its own
---words; a failed call (no answer, a 5xx) has no status. A 429 is waited for once, as its Retry-After says or a minute.
---@param opts { base_url?: string, timeout?: integer }
---@param path string
---@param query table<string, string|number|nil>
---@param done fun(answer: table|nil, err: { status?: integer, message: string }|nil)
---@param attempt? integer
function M.get(opts, path, query, done, attempt)
  local base = ((opts and opts.base_url) or M.BASE_URL):gsub("/+$", "")
  local command = {
    "curl", "-sS", "--compressed",
    "--max-time", tostring((opts and opts.timeout) or 30),
    "-H", "Accept: application/json",
    "-A", "copilotchat-datacircle/" .. M.VERSION,
    "-w", "\n%{http_code} %header{retry-after}",
    base .. path .. search(query),
  }
  local ok, started = pcall(vim.system, command, { text = true }, function(out)
    vim.schedule(function()
      local body, status, retry_after = (out.stdout or ""):match("^(.*)\n(%d%d%d) ?(%S*)$")
      status = tonumber(status)
      if out.code ~= 0 or not status or status == 0 then
        local why = vim.trim(out.stderr or "")
        return done(nil, { message = "datacircle: " .. (why ~= "" and why or ("curl exited " .. tostring(out.code))) })
      end
      if status == 429 and (attempt or 0) == 0 then
        local wait = tonumber(retry_after)
        if not wait or wait < 1 or wait > 60 then wait = 60 end
        return vim.defer_fn(function() M.get(opts, path, query, done, 1) end, math.floor(wait * 1000))
      end
      local decoded_ok, answer = pcall(vim.json.decode, body)
      if status >= 400 and status < 500 then
        local message = decoded_ok and type(answer) == "table" and type(answer.error) == "string" and answer.error or ("HTTP " .. status)
        return done(nil, { status = status, message = message })
      end
      if status >= 300 or not decoded_ok then
        return done(nil, { message = "datacircle: HTTP " .. status })
      end
      done(answer)
    end)
  end)
  if not ok then
    -- No curl on this machine: said as the call's error.
    vim.schedule(function() done(nil, { message = "datacircle: " .. tostring(started) }) end)
  end
end

return M
