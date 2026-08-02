--!nonstrict
-- live-file-search — launcher provider for the noctalia launcher.
--
-- `/fso <text>` behaves exactly like `/fs`, but activating a result opens its
-- location in nemo instead of opening it with xdg-open (the old script's
-- Alt+Enter behavior): a folder result opens the folder itself, a file opens
-- its parent. The fd walk, exclude list, 60s cache and path-aware ranking are
-- shared with launcher.luau; entry scripts are standalone files, so the query
-- logic is duplicated here with only the activate action changed.

local INDEX_TTL_MS = 60 * 1000
local BUILD_TIMEOUT = 60000
local QUERY_TIMEOUT = 15000

local busy = false
local pendingQuery = nil
local forceBuild = false
local indexPath = nil

local function tr(key, args)
  return noctalia.tr(key, args)
end

local function trim(value)
  return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function shellQuote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

-- fzf learned --scheme in 0.36; an older build would exit on the unknown
-- option, so probe once and fall back to default ranking.
local schemeSupported = false

local function probeFzfScheme()
  noctalia.runAsync("fzf --version 2>/dev/null", function(result)
    local major, minor = (result.stdout or ""):match("(%d+)%.(%d+)")
    major, minor = tonumber(major), tonumber(minor)
    schemeSupported = major ~= nil and minor ~= nil and (major > 0 or minor >= 36)
  end, 5000)
end

-- Path-aware ranking: a match starting a file or folder name wins, so
-- 'config' finds .ssh/config and not some deep .../Configs/ directory.
local function rankingFlag()
  return schemeSupported and " --scheme=path" or ""
end

local function dataDir()
  local dir, err = noctalia.pluginDataDir()
  if dir == nil then
    noctalia.log("live-file-search: pluginDataDir failed: " .. tostring(err))
  end
  return dir
end

local function searchRoot()
  local dir = noctalia.getConfig("search_folder")
  if type(dir) ~= "string" or dir == "" then
    dir = noctalia.getenv("HOME") or "/tmp"
  end
  return noctalia.expandPath(dir)
end

local function maxResults()
  local raw = noctalia.getConfig("max_results")
  if type(raw) == "number" and raw >= 1 then
    return math.floor(raw)
  end
  return 15
end

local function excludeArgs()
  local raw = noctalia.getConfig("exclude_dirs")
  if type(raw) ~= "string" then
    raw = ".git, node_modules, .cache, .local/share/Trash, target, __pycache__, .npm, venv, .venv"
  end
  local parts = {}
  for entry in raw:gmatch("[^,;]+") do
    local name = trim(entry)
    if name ~= "" then
      table.insert(parts, "--exclude " .. shellQuote(name))
    end
  end
  return table.concat(parts, " ")
end

-- The fd list is fresh when the index file exists and was written less than a
-- minute ago (fileInfo returns unix seconds, nowMs milliseconds).
local function indexFresh()
  if indexPath == nil or not noctalia.fileExists(indexPath) then
    return false
  end
  local info = noctalia.fileInfo(indexPath)
  if type(info) ~= "table" or type(info.mtime) ~= "number" then
    return false
  end
  return (noctalia.nowMs() - info.mtime * 1000) < INDEX_TTL_MS
end

local function noopRow(title)
  return { id = "noop", title = title, glyph = "info-circle" }
end

local function rebuildRow()
  return {
    id = "rebuild",
    title = tr("rebuild"),
    subtitle = searchRoot(),
    glyph = "refresh",
  }
end

-- One fd walk, written atomically to the plugin data dir. The list is what
-- every keystroke filters against until it goes stale.
local function buildIndex(query, done)
  local dir = dataDir()
  local cmd = "INDEX=" .. shellQuote(dir .. "/index")
    .. "\nTMP=$(mktemp \"$INDEX.XXXXXX\") || exit 1"
    -- Files and folders in one walk. fd marks directories with a trailing
    -- '/' itself, so the launcher can tell them apart (folder glyph; Enter
    -- on a folder opens it in the file manager).
    .. "\nfd . " .. shellQuote(searchRoot()) .. " " .. excludeArgs()
    .. ' > "$TMP" 2>/dev/null'
    .. '\nmv -f "$TMP" "$INDEX"'
  local ok = noctalia.runAsync(cmd, function(result)
    if result.exitCode ~= 0 or result.timedOut then
      launcher.setResults(query, { noopRow(tr("err_index")) })
      done(false)
      return
    end
    done(true)
  end, BUILD_TIMEOUT)
  if not ok then
    launcher.setResults(query, { noopRow(tr("err_spawn")) })
    done(false)
  end
end

local runQuery

runQuery = function(query)
  if busy then
    pendingQuery = query
    return
  end
  local dir = dataDir()
  if dir == nil then
    launcher.setResults(query, { noopRow(tr("err_index")) })
    return
  end
  local text = trim(query)
  local limit = maxResults()
  busy = true
  local cmd
  if text == "" then
    cmd = "head -n " .. limit .. " " .. shellQuote(dir .. "/index") .. " 2>/dev/null"
  else
    cmd = "fzf" .. rankingFlag() .. " --filter=" .. shellQuote(text) .. " < " .. shellQuote(dir .. "/index")
      .. " 2>/dev/null | head -n " .. limit
  end
  local ok = noctalia.runAsync(cmd, function(result)
    busy = false
    local rows = {}
    if not result.timedOut then
      for line in (result.stdout or ""):gmatch("[^\n]+") do
        local isDir = line:sub(-1) == "/"
        local clean = line:gsub("/+$", "")
        table.insert(rows, {
          id = "reveal:" .. line,
          title = clean:match("[^/]+$") or clean,
          subtitle = line,
          glyph = isDir and "folder" or "file",
        })
      end
    end
    if #rows == 0 and text ~= "" then
      table.insert(rows, noopRow(tr("no_matches", { query = text })))
    end
    if text == "" then
      table.insert(rows, rebuildRow())
    end
    launcher.setResults(query, rows)
    if pendingQuery ~= nil and pendingQuery ~= query then
      local nextQuery = pendingQuery
      pendingQuery = nil
      runQuery(nextQuery)
    end
  end, QUERY_TIMEOUT)
  if not ok then
    busy = false
  end
end

-- Build the fd list on first use and whenever it goes stale (or when the
-- rebuild row was activated), then run the query against it.
local function ensureIndex(query, thenRun)
  if forceBuild or not indexFresh() then
    forceBuild = false
    launcher.setResults(query, { noopRow(tr("indexing")) })
    buildIndex(query, function(ok)
      if ok then
        thenRun(query)
      end
    end)
  else
    thenRun(query)
  end
end

function onQuery(query)
  if not noctalia.commandExists("fd") then
    launcher.setResults(query, { noopRow(tr("err_no_fd")) })
    return
  end
  if not noctalia.commandExists("fzf") then
    launcher.setResults(query, { noopRow(tr("err_no_fzf")) })
    return
  end
  if not noctalia.commandExists("nemo") then
    launcher.setResults(query, { noopRow(tr("err_no_nemo")) })
    return
  end
  local dir = dataDir()
  if dir == nil then
    launcher.setResults(query, { noopRow(tr("err_index")) })
    return
  end
  indexPath = dir .. "/index"
  ensureIndex(query, runQuery)
end

function onActivate(id)
  if id == "rebuild" then
    -- Rewriting the query keeps the launcher open and re-enters onQuery,
    -- which consumes the flag and rebuilds with "Indexing files…" on screen.
    forceBuild = true
    launcher.setQuery("")
    return
  end
  local path = id:match("^reveal:(.+)$")
  if path == nil then
    return
  end
  local clean = path:gsub("/+$", "")
  -- A folder result opens the folder itself; a file opens its parent.
  local folder = (path:sub(-1) == "/") and clean or (clean:match("^(.*)/[^/]+$") or ".")
  noctalia.runAsync("nemo " .. shellQuote(folder) .. " >/dev/null 2>&1")
end

probeFzfScheme()
