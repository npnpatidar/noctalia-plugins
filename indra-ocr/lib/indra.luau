--!nonstrict
-- Pure helpers shared by the widget entry and the unit tests. Keeping the
-- command building and text cleanup here makes the behavior testable without a
-- running Noctalia shell.

local M = {}

M.CAPTURE_TIMEOUT_MS = 15000
M.SELECTION_TIMEOUT_MS = 60000
M.DEFAULT_OCR_TIMEOUT_SECONDS = 300
M.MIN_OCR_TIMEOUT_SECONDS = 5
M.MAX_OCR_TIMEOUT_SECONDS = 3600

local VALID_CAPTURE_MODES = {
  all = true,
  focused = true,
  window = true,
  region = true,
}

-- Explicit request wins; otherwise use the configured mode; unknown values fall
-- back to "all" so an old or hand-edited config can never stall the widget.
function M.resolveCaptureMode(requested, configured)
  if type(requested) == "string" and VALID_CAPTURE_MODES[requested] then
    return requested
  end
  if type(configured) == "string" and VALID_CAPTURE_MODES[configured] then
    return configured
  end
  return "all"
end

-- Noctalia's runAsync callback caps a command at 60 seconds, so OCR runs as a
-- detached shell command wrapped in `timeout` and the widget polls for its exit
-- marker. Clamp the user setting to a sane range.
function M.ocrTimeoutSeconds(value, fallback)
  local seconds = tonumber(value)
  if seconds == nil then
    seconds = fallback or M.DEFAULT_OCR_TIMEOUT_SECONDS
  end
  seconds = math.floor(seconds + 0.5)
  if seconds < M.MIN_OCR_TIMEOUT_SECONDS then
    return M.MIN_OCR_TIMEOUT_SECONDS
  end
  if seconds > M.MAX_OCR_TIMEOUT_SECONDS then
    return M.MAX_OCR_TIMEOUT_SECONDS
  end
  return seconds
end

function M.shellQuote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

-- Capture the focused window through Noctalia's own screenshot service so the
-- plugin does not depend on a compositor-specific command. The PNG arrives on
-- stdin; write it to a temporary file and move it into place atomically so the
-- poller never reads a partial image.
function M.buildWindowPipeCommand(destination, tempPath)
  return "umask 077; cat > "
    .. M.shellQuote(tempPath)
    .. " && mv "
    .. M.shellQuote(tempPath)
    .. " "
    .. M.shellQuote(destination)
end

function M.buildWindowCaptureArgs(command, destination, tempPath)
  -- Override the user's screenshot output policy so OCR never saves a file,
  -- copies the image, or opens the annotation editor.
  return {
    command,
    "msg",
    "screenshot-window",
    "--no-save-to-file",
    "--no-copy-to-clipboard",
    "--no-annotate",
    "--pipe-to-command",
    "--pipe-command",
    M.buildWindowPipeCommand(destination, tempPath),
  }
end

-- Detached OCR command: stdout/stderr go to files, `timeout` enforces the
-- configured limit, and the exit code lands in a marker file that update()
-- polls. This avoids Noctalia's 60-second runAsync callback cap.
function M.buildOcrShellCommand(args, timeoutSeconds, stdoutPath, stderrPath, exitPath)
  local parts = { "timeout", tostring(M.ocrTimeoutSeconds(timeoutSeconds)) }
  for _, arg in ipairs(args) do
    parts[#parts + 1] = M.shellQuote(arg)
  end
  return table.concat(parts, " ")
    .. " > "
    .. M.shellQuote(stdoutPath)
    .. " 2> "
    .. M.shellQuote(stderrPath)
    .. "; printf '%s' \"$?\" > "
    .. M.shellQuote(exitPath)
end

function M.parseExitCode(raw)
  local code = tostring(raw or ""):match("^%s*(%d+)%s*$")
  if code == nil then
    return nil
  end
  return tonumber(code)
end

-- slurp prints a grim geometry string such as "120,240 640x480". Keep only a
-- complete, usable rectangle so malformed or empty selections are rejected
-- before they reach grim.
function M.parseSelection(stdout)
  local text = tostring(stdout or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local geometry = text:match("^(%-?%d+,%-?%d+ %d+x%d+)$")
  return geometry
end

function M.buildCaptureArgs(command, mode, outputName, destination, region)
  local args = { command }
  if region ~= nil then
    args[#args + 1] = "-g"
    args[#args + 1] = region
  elseif mode == "focused" and outputName ~= nil and outputName ~= "" then
    args[#args + 1] = "-o"
    args[#args + 1] = outputName
  end
  args[#args + 1] = destination
  return args
end

-- Logical size of the bar strip to leave out of the screenshot. The bar is
-- inset from the screen edge by margin_edge, and safety covers its capsule
-- border and shadow. grim's -g takes layout (logical) coordinates, so the
-- output scale is not involved.
function M.barStripLogicalPixels(thickness, marginEdge, safety)
  local total = (tonumber(thickness) or 0) + (tonumber(marginEdge) or 0) + (tonumber(safety) or 0)
  if total <= 0 then
    return 0
  end
  return math.ceil(total)
end

-- grim can capture a sub-rectangle of the layout, so the bar strip is left out
-- without a second image-processing step. Returns "x,y wxh" in logical layout
-- coordinates, or nil when the capture should stay full-size.
--
-- "all" uses the bounding box of the selected outputs. A horizontal row of
-- monitors shares one top edge, so one full-width crop removes each bar. Bars
-- on monitors with different vertical offsets are not all removed by a single
-- rectangle; the helper intentionally stays simple.
function M.captureRegion(outputs, mode, focusedName, position, strip)
  if type(outputs) ~= "table" or #outputs == 0 then
    return nil
  end
  if position ~= "top" and position ~= "bottom" then
    return nil
  end
  strip = tonumber(strip) or 0
  if strip <= 0 then
    return nil
  end

  local left, top, right, bottom
  for _, output in ipairs(outputs) do
    local x = tonumber(output.x)
    local y = tonumber(output.y)
    local width = tonumber(output.width)
    local height = tonumber(output.height)
    if x ~= nil and y ~= nil and width ~= nil and height ~= nil then
      local selected = mode ~= "focused"
        or (focusedName ~= nil and output.name == focusedName)
        or output.focused == true
      if selected then
        if left == nil or x < left then
          left = x
        end
        if top == nil or y < top then
          top = y
        end
        if right == nil or x + width > right then
          right = x + width
        end
        if bottom == nil or y + height > bottom then
          bottom = y + height
        end
      end
    end
  end

  if left == nil then
    return nil
  end
  if position == "top" then
    top = top + strip
  else
    bottom = bottom - strip
  end
  local regionWidth = right - left
  local regionHeight = bottom - top
  if regionWidth <= 0 or regionHeight <= 0 then
    return nil
  end
  return string.format("%d,%d %dx%d", left, top, regionWidth, regionHeight)
end

function M.buildOcrArgs(command, imagePath, options)
  options = options or {}
  local args = { command, imagePath, "--format", "text" }
  if options.math == true then
    args[#args + 1] = "--math"
  end
  if options.keepFurniture == true then
    args[#args + 1] = "--keep-furniture"
  end
  return args
end

-- indra-ocr prints plain text. Trim the trailing newline and normalize CRLF,
-- but leave meaningful blank lines inside the text alone.
function M.cleanText(stdout)
  local text = stdout or ""
  text = text:gsub("\r\n", "\n")
  text = text:gsub("^%s+", "")
  text = text:gsub("%s+$", "")
  return text
end

function M.charCount(text)
  if type(utf8) == "table" and utf8.len ~= nil then
    return utf8.len(text) or #text
  end
  return #text
end

-- A compact, single-line reason for a failed subprocess. Errors are shown in a
-- tooltip and a notification, so avoid dumping a whole stderr stream there.
function M.firstLine(text)
  local value = (text or ""):gsub("\r\n", "\n")
  local line = value:match("^%s*([^\n]*)") or ""
  line = line:gsub("%s+$", "")
  if #line > 160 then
    line = line:sub(1, 157) .. "..."
  end
  return line
end

-- The Noctalia CLI prints "ok" on success and "error: ..." (with a non-zero
-- exit code) on failure.
function M.isOkResponse(stdout)
  return M.firstLine(stdout) == "ok"
end

return M
