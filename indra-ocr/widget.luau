--!nonstrict
-- Screen-to-text bar widget backed by indra-ocr.
--
-- Left click captures the screen into the plugin's data directory, runs
-- indra-ocr with --format text, and copies the result to the clipboard.
-- Everything except the initial render happens asynchronously, so the shell
-- stays responsive during the several seconds a full-screen OCR can take.

local ocr = require("./lib/indra.luau")

local function config(key, fallback)
  local value = noctalia.getConfig(key)
  if value == nil then
    return fallback
  end
  return value
end

local function resolveCommand(value, fallback)
  local command = value
  if type(command) ~= "string" or command == "" then
    command = fallback
  end
  if command:sub(1, 1) == "~" then
    command = noctalia.expandPath(command)
  end
  return command
end

local function commandAvailable(command)
  if command:find("/", 1, true) ~= nil then
    return noctalia.fileExists(command)
  end
  return noctalia.commandExists(command)
end

local indraCommand = resolveCommand(config("indra_ocr_path", "indra-ocr"), "indra-ocr")
local grimCommand = resolveCommand(config("grim_path", "grim"), "grim")
local slurpCommand = resolveCommand(config("slurp_path", "slurp"), "slurp")
local noctaliaCommand = resolveCommand(config("noctalia_path", "noctalia"), "noctalia")
local captureMode = ocr.resolveCaptureMode(nil, config("capture_mode", "all"))
local ocrTimeoutSeconds = ocr.ocrTimeoutSeconds(
  config("ocr_timeout", ocr.DEFAULT_OCR_TIMEOUT_SECONDS),
  ocr.DEFAULT_OCR_TIMEOUT_SECONDS
)
local wantMath = config("math", false) == true
local keepFurniture = config("keep_furniture", false) == true
local notifyEnabled = config("notify", true) ~= false
local excludeBar = config("exclude_bar", true) ~= false
local barNameSetting = config("bar_name", "")
if type(barNameSetting) ~= "string" then
  barNameSetting = ""
end
local idleGlyph = config("glyph", "text-recognition")
if type(idleGlyph) ~= "string" or idleGlyph == "" then
  idleGlyph = "text-recognition"
end

local busy = false
local state = "idle" -- idle | busy | success | error
local detail = ""
local resetAt = 0
local pendingOcr = nil
local pendingWindow = nil

local function resolveBar()
  local name = barNameSetting
  if name == "" then
    name = noctalia.getSetting("bar.order[0]") or "main"
  end
  local bar = noctalia.getSetting("bar." .. name)
  if type(bar) ~= "table" and barNameSetting ~= "" then
    name = noctalia.getSetting("bar.order[0]") or "main"
    bar = noctalia.getSetting("bar." .. name)
  end
  if type(bar) ~= "table" then
    return {
      name = name,
      position = "top",
      thickness = 34,
      marginEdge = 2,
    }
  end
  return {
    name = name,
    position = bar.position or "top",
    thickness = tonumber(bar.thickness) or 34,
    marginEdge = tonumber(bar.margin_edge) or 2,
  }
end

local function findMissingCommand(mode, needsCapture)
  if needsCapture then
    if mode == "window" then
      if not commandAvailable(noctaliaCommand) then
        return noctaliaCommand
      end
    else
      if not commandAvailable(grimCommand) then
        return grimCommand
      end
      if mode == "region" and not commandAvailable(slurpCommand) then
        return slurpCommand
      end
    end
  end
  if not commandAvailable(indraCommand) then
    return indraCommand
  end
  return nil
end

local function render()
  local missingCommand = findMissingCommand(captureMode, true)
  if state == "busy" then
    barWidget.setGlyph("loader")
    barWidget.setText("OCR")
    if detail ~= "" then
      barWidget.setTooltip(detail)
    else
      barWidget.setTooltip(noctalia.tr("tooltip.busy"))
    end
    barWidget.setGlyphColor("primary")
  elseif state == "success" then
    barWidget.setGlyph("check")
    barWidget.setText("OCR")
    barWidget.setTooltip(detail)
    barWidget.setGlyphColor("primary")
  elseif state == "error" then
    barWidget.setGlyph("alert-triangle")
    barWidget.setText("OCR")
    barWidget.setTooltip(detail)
    barWidget.setGlyphColor("on_surface")
  else
    barWidget.setGlyph(idleGlyph)
    barWidget.setText("")
    if missingCommand ~= nil then
      barWidget.setTooltip(noctalia.tr("tooltip.missing", { command = missingCommand }))
    else
      barWidget.setTooltip(noctalia.tr("tooltip.idle"))
    end
    barWidget.setGlyphColor("on_surface")
  end
end

local function setState(nextState, message)
  state = nextState
  detail = message or ""
  if nextState == "success" then
    resetAt = noctalia.nowMs() + 5000
  elseif nextState == "error" then
    resetAt = noctalia.nowMs() + 10000
  else
    resetAt = 0
  end
  render()
end

local function failureReason(result)
  if result == nil then
    return "unknown error"
  end
  if result.timedOut then
    return noctalia.tr("error.timed_out")
  end
  local stderr = ocr.firstLine(result.stderr)
  if stderr ~= "" then
    return stderr
  end
  local stdout = ocr.firstLine(result.stdout)
  if stdout ~= "" then
    return stdout
  end
  return string.format("exit code %d", result.exitCode or -1)
end

local function run(sourcePath, requestedMode)
  if busy then
    return
  end

  local mode = ocr.resolveCaptureMode(requestedMode, captureMode)
  local missingCommand = findMissingCommand(mode, sourcePath == nil)
  if missingCommand ~= nil then
    local message = noctalia.tr("error.missing_command", { command = missingCommand })
    setState("error", message)
    if notifyEnabled then
      noctalia.notifyError(noctalia.tr("notify.failed.title"), message)
    end
    return
  end

  if sourcePath ~= nil and sourcePath:sub(1, 1) == "~" then
    sourcePath = noctalia.expandPath(sourcePath)
  end

  local dataDir = noctalia.pluginDataDir()
  if dataDir == nil then
    local message = noctalia.tr("error.no_data_dir")
    setState("error", message)
    if notifyEnabled then
      noctalia.notifyError(noctalia.tr("notify.failed.title"), message)
    end
    return
  end

  local started = noctalia.nowMs()
  local runDir = dataDir .. "/ocr-" .. tostring(started)
  local ok, dirError = noctalia.mkdirAll(runDir)
  if not ok then
    local message = noctalia.tr("error.output_dir", {
      reason = tostring(dirError or "unknown error"),
    })
    setState("error", message)
    if notifyEnabled then
      noctalia.notifyError(noctalia.tr("notify.failed.title"), message)
    end
    return
  end

  busy = true
  local imagePath = sourcePath
  local stdoutPath = runDir .. "/stdout.txt"
  local stderrPath = runDir .. "/stderr.txt"
  local exitPath = runDir .. "/exit.txt"

  local function cleanup()
    noctalia.runAsync({ "rm", "-rf", runDir })
  end

  local function fail(message)
    pendingOcr = nil
    pendingWindow = nil
    cleanup()
    busy = false
    setState("error", message)
    if notifyEnabled then
      noctalia.notifyError(noctalia.tr("notify.failed.title"), message)
    end
  end

  local function cancel()
    pendingOcr = nil
    pendingWindow = nil
    cleanup()
    busy = false
    setState("idle")
  end

  local onOcr

  local function startOcr()
    local args = ocr.buildOcrArgs(indraCommand, imagePath, {
      math = wantMath,
      keepFurniture = keepFurniture,
    })
    local command = ocr.buildOcrShellCommand(
      args,
      ocrTimeoutSeconds,
      stdoutPath,
      stderrPath,
      exitPath
    )
    local accepted = noctalia.runAsync(command)
    if not accepted then
      fail(noctalia.tr("error.ocr_start"))
      return
    end

    pendingOcr = {
      exitPath = exitPath,
      stdoutPath = stdoutPath,
      stderrPath = stderrPath,
      deadline = noctalia.nowMs() + ocrTimeoutSeconds * 1000 + 15000,
      onComplete = onOcr,
      onTimeout = function()
        fail(noctalia.tr("error.ocr_timeout", {
          seconds = tostring(ocrTimeoutSeconds),
        }))
      end,
    }
  end

  local function onCapture(result)
    if result.timedOut then
      fail(noctalia.tr("error.capture_timeout"))
    elseif (result.exitCode or 0) ~= 0 then
      fail(noctalia.tr("error.capture_failed", { reason = failureReason(result) }))
    elseif not noctalia.fileExists(imagePath) then
      fail(noctalia.tr("error.no_screenshot"))
    else
      startOcr()
    end
  end

  onOcr = function(result)
    if result.timedOut then
      fail(noctalia.tr("error.ocr_timeout", {
        seconds = tostring(ocrTimeoutSeconds),
      }))
    elseif (result.exitCode or 0) ~= 0 then
      fail(noctalia.tr("error.ocr_failed", { reason = failureReason(result) }))
    else
      local text = ocr.cleanText(result.stdout)
      if text == "" then
        fail(noctalia.tr("error.empty_text"))
      elseif not noctalia.copyToClipboard(text, "text/plain") then
        fail(noctalia.tr("error.clipboard"))
      else
        cleanup()
        busy = false
        local count = ocr.charCount(text)
        local seconds = math.max(0, (noctalia.nowMs() - started) / 1000)
        setState("success", noctalia.tr("tooltip.success", {
          count = tostring(count),
          seconds = string.format("%.1f", seconds),
        }))
        if notifyEnabled then
          noctalia.notify(noctalia.tr("notify.done.title"), noctalia.tr("notify.done.body", {
            count = tostring(count),
          }))
        end
      end
    end
  end

  local function startCapture(regionOverride)
    local focusedName = noctalia.focusedOutputName()
    local region = regionOverride
    if region == nil and excludeBar then
      local bar = resolveBar()
      local strip = ocr.barStripLogicalPixels(bar.thickness, bar.marginEdge, 2)
      region = ocr.captureRegion(noctalia.outputs(), mode, focusedName, bar.position, strip)
    end
    local args = ocr.buildCaptureArgs(grimCommand, mode, focusedName, imagePath, region)
    local accepted = noctalia.runAsync(args, onCapture, ocr.CAPTURE_TIMEOUT_MS)
    if not accepted then
      fail(noctalia.tr("error.capture_start"))
    end
  end

  local function startSelection()
    local accepted = noctalia.runAsync({ slurpCommand }, function(result)
      if result.timedOut then
        fail(noctalia.tr("error.selection_timeout"))
      elseif (result.exitCode or 0) ~= 0 then
        local stderr = ocr.firstLine(result.stderr)
        if stderr ~= "" then
          fail(noctalia.tr("error.selection_failed", { reason = stderr }))
        else
          cancel()
        end
      else
        local region = ocr.parseSelection(result.stdout)
        if region == nil then
          fail(noctalia.tr("error.selection_invalid"))
        else
          startCapture(region)
        end
      end
    end, ocr.SELECTION_TIMEOUT_MS)
    if not accepted then
      fail(noctalia.tr("error.selection_start"))
    end
  end

  local function startWindowCapture()
    local tmpPath = imagePath .. ".tmp"
    local args = ocr.buildWindowCaptureArgs(noctaliaCommand, imagePath, tmpPath)
    local accepted = noctalia.runAsync(args, function(result)
      if result.timedOut then
        fail(noctalia.tr("error.capture_timeout"))
      elseif (result.exitCode or 0) ~= 0 then
        fail(noctalia.tr("error.window_capture_failed", { reason = failureReason(result) }))
      elseif not ocr.isOkResponse(result.stdout) then
        fail(noctalia.tr("error.window_capture_failed", { reason = failureReason(result) }))
      else
        pendingWindow = {
          path = imagePath,
          deadline = noctalia.nowMs() + ocr.CAPTURE_TIMEOUT_MS,
          onReady = startOcr,
          onTimeout = function()
            fail(noctalia.tr("error.capture_timeout"))
          end,
        }
      end
    end, ocr.CAPTURE_TIMEOUT_MS)
    if not accepted then
      fail(noctalia.tr("error.capture_start"))
    end
  end

  setState("busy", noctalia.tr("tooltip.busy"))

  if imagePath ~= nil then
    if not noctalia.fileExists(imagePath) then
      fail(noctalia.tr("error.no_source"))
      return
    end
    startOcr()
    return
  end

  imagePath = runDir .. (mode == "window" and "/window.png" or "/screen.png")
  if mode == "region" then
    setState("busy", noctalia.tr("tooltip.selecting"))
    startSelection()
  elseif mode == "window" then
    startWindowCapture()
  else
    startCapture(nil)
  end
end

local function finishPendingWindow()
  local pending = pendingWindow
  if pending == nil then
    return
  end

  if noctalia.fileExists(pending.path) then
    pendingWindow = nil
    pending.onReady()
  elseif noctalia.nowMs() >= pending.deadline then
    pendingWindow = nil
    pending.onTimeout()
  end
end

local function finishPendingOcr()
  local pending = pendingOcr
  if pending == nil then
    return
  end

  if noctalia.fileExists(pending.exitPath) then
    local code = ocr.parseExitCode(noctalia.readFile(pending.exitPath))
    if code == nil then
      return
    end
    local stdout = noctalia.readFile(pending.stdoutPath) or ""
    local stderr = noctalia.readFile(pending.stderrPath) or ""
    pendingOcr = nil
    pending.onComplete({
      exitCode = code,
      stdout = stdout,
      stderr = stderr,
      timedOut = code == 124,
    })
  elseif noctalia.nowMs() >= pending.deadline then
    pendingOcr = nil
    pending.onTimeout()
  end
end

render()

function update()
  noctalia.setUpdateInterval(1000)
  finishPendingWindow()
  finishPendingOcr()
  if resetAt > 0 and noctalia.nowMs() >= resetAt then
    resetAt = 0
    if not busy then
      setState("idle")
    end
  end
end

function onClick()
  run(nil, nil)
end

function onRightClick()
  run(nil, "region")
end

-- Manual trigger and test hook:
--   noctalia msg plugin naresh/indra-ocr:ocr focused ocr-screen
--   noctalia msg plugin naresh/indra-ocr:ocr focused ocr-window
--   noctalia msg plugin naresh/indra-ocr:ocr focused ocr-region
--   noctalia msg plugin naresh/indra-ocr:ocr focused run
--   noctalia msg plugin naresh/indra-ocr:ocr focused run /path/to/image.png
-- With a path, the screenshot step is skipped and that file is OCR'd.
function onIpc(event, payload)
  local path = nil
  if type(payload) == "string" and payload ~= "" then
    path = payload
  end
  if event == "run" or event == "ocr" then
    run(path, nil)
  elseif event == "ocr-screen" or event == "ocr-fullscreen" then
    run(path, "all")
  elseif event == "ocr-window" then
    run(path, "window")
  elseif event == "ocr-region" then
    run(path, "region")
  end
end
