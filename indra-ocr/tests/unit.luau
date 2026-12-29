--!nonstrict
-- Unit tests for the pure helpers. Run with: tests/run.sh

-- Standalone Luau resolves modules without the .luau extension; the Noctalia
-- runtime uses the extension (widget.luau has that form).
local ocr = require("../lib/indra")

local failures = 0

local function check(name, condition, detail)
  if condition then
    print("ok   " .. name)
  else
    failures += 1
    print("FAIL " .. name .. (detail and (" -- " .. detail) or ""))
  end
end

local function join(values)
  return table.concat(values, "|")
end

local function eq(name, actual, expected)
  check(name, actual == expected, string.format("expected %q, got %q", tostring(expected), tostring(actual)))
end

eq(
  "capture: all outputs",
  join(ocr.buildCaptureArgs("grim", "all", "eDP-1", "/tmp/shot.png")),
  "grim|/tmp/shot.png"
)
eq(
  "capture: focused output",
  join(ocr.buildCaptureArgs("grim", "focused", "eDP-1", "/tmp/shot.png")),
  "grim|-o|eDP-1|/tmp/shot.png"
)
eq(
  "capture: focused without an output falls back to all",
  join(ocr.buildCaptureArgs("grim", "focused", nil, "/tmp/shot.png")),
  "grim|/tmp/shot.png"
)
eq(
  "capture: region replaces the output selector",
  join(ocr.buildCaptureArgs("grim", "focused", "eDP-1", "/tmp/shot.png", "0,38 1920x1042")),
  "grim|-g|0,38 1920x1042|/tmp/shot.png"
)
eq(
  "capture: all outputs with a region",
  join(ocr.buildCaptureArgs("grim", "all", nil, "/tmp/shot.png", "0,38 4480x1402")),
  "grim|-g|0,38 4480x1402|/tmp/shot.png"
)

eq("selection: slurp geometry", ocr.parseSelection("120,240 640x480\n"), "120,240 640x480")
eq("selection: negative origin", ocr.parseSelection("-1920,0 1920x1080"), "-1920,0 1920x1080")
eq("selection: trims whitespace", ocr.parseSelection("  10,20 30x40  "), "10,20 30x40")
eq("selection: empty", ocr.parseSelection(""), nil)
eq("selection: nil", ocr.parseSelection(nil), nil)
eq("selection: incomplete", ocr.parseSelection("10,20"), nil)
eq("selection: non-numeric", ocr.parseSelection("abc"), nil)
check("timeouts: selection is long enough for dragging", ocr.SELECTION_TIMEOUT_MS >= 30000)

eq(
  "ocr: defaults",
  join(ocr.buildOcrArgs("indra-ocr", "/tmp/shot.png", {})),
  "indra-ocr|/tmp/shot.png|--format|text"
)
eq(
  "ocr: math and furniture flags",
  join(ocr.buildOcrArgs("indra-ocr", "/tmp/shot.png", { math = true, keepFurniture = true })),
  "indra-ocr|/tmp/shot.png|--format|text|--math|--keep-furniture"
)
eq(
  "ocr: false flags stay out",
  join(ocr.buildOcrArgs("indra-ocr", "/tmp/shot.png", { math = false, keepFurniture = false })),
  "indra-ocr|/tmp/shot.png|--format|text"
)

eq("bar strip: thickness plus margin plus safety", ocr.barStripLogicalPixels(34, 2, 2), 38)
eq("bar strip: fractional values round up", ocr.barStripLogicalPixels(34.5, 2, 2), 39)
eq("bar strip: zero is skipped", ocr.barStripLogicalPixels(0, 0, 0), 0)
eq("bar strip: missing values are skipped", ocr.barStripLogicalPixels(nil, nil, nil), 0)

local outputs = {
  { name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, focused = true },
  { name = "DP-1", x = 1920, y = 0, width = 2560, height = 1440, scale = 1.5, focused = false },
}
eq(
  "region: focused top",
  ocr.captureRegion(outputs, "focused", "eDP-1", "top", 38),
  "0,38 1920x1042"
)
eq(
  "region: focused bottom",
  ocr.captureRegion(outputs, "focused", "eDP-1", "bottom", 38),
  "0,0 1920x1042"
)
eq(
  "region: all outputs share a top crop",
  ocr.captureRegion(outputs, "all", nil, "top", 38),
  "0,38 4480x1402"
)
eq(
  "region: all outputs share a bottom crop",
  ocr.captureRegion(outputs, "all", nil, "bottom", 38),
  "0,0 4480x1402"
)
eq(
  "region: vertical bar is skipped",
  ocr.captureRegion(outputs, "focused", "eDP-1", "left", 38),
  nil
)
eq(
  "region: zero strip is skipped",
  ocr.captureRegion(outputs, "focused", "eDP-1", "top", 0),
  nil
)
eq("region: empty outputs is skipped", ocr.captureRegion({}, "all", nil, "top", 38), nil)
eq("region: nil outputs is skipped", ocr.captureRegion(nil, "all", nil, "top", 38), nil)
eq(
  "region: unknown focused output falls back to the focused flag",
  ocr.captureRegion(outputs, "focused", "HDMI-1", "top", 38),
  "0,38 1920x1042"
)
eq(
  "region: focused flag is the fallback",
  ocr.captureRegion(outputs, "focused", nil, "top", 38),
  "0,38 1920x1042"
)
eq(
  "region: no focused output or flag is skipped",
  ocr.captureRegion({
    { name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, focused = false },
  }, "focused", "HDMI-1", "top", 38),
  nil
)
eq(
  "region: outputs without geometry are skipped",
  ocr.captureRegion({ { name = "eDP-1", focused = true } }, "focused", "eDP-1", "top", 38),
  nil
)

eq("mode: explicit window wins", ocr.resolveCaptureMode("window", "all"), "window")
eq("mode: nil uses configured mode", ocr.resolveCaptureMode(nil, "focused"), "focused")
eq("mode: unknown configured mode falls back to all", ocr.resolveCaptureMode(nil, "bogus"), "all")
eq("mode: unknown request falls back to configured mode", ocr.resolveCaptureMode("bogus", "region"), "region")
eq("mode: both invalid fall back to all", ocr.resolveCaptureMode(42, false), "all")

eq(
  "window pipe: quotes both paths",
  ocr.buildWindowPipeCommand("/tmp/a b.png", "/tmp/a b.png.tmp"),
  "umask 077; cat > '/tmp/a b.png.tmp' && mv '/tmp/a b.png.tmp' '/tmp/a b.png'"
)
check(
  "window pipe: escapes single quotes",
  string.find(
    ocr.buildWindowPipeCommand("/tmp/o'b.png", "/tmp/o'b.png.tmp"),
    "'/tmp/o'\\''b.png.tmp'",
    1,
    true
  ) ~= nil
)
eq(
  "window capture: argv overrides output policy and pipes to file",
  join(ocr.buildWindowCaptureArgs("noctalia", "/tmp/w.png", "/tmp/w.png.tmp")),
  "noctalia|msg|screenshot-window|--no-save-to-file|--no-copy-to-clipboard|--no-annotate|--pipe-to-command|--pipe-command|umask 077; cat > '/tmp/w.png.tmp' && mv '/tmp/w.png.tmp' '/tmp/w.png'"
)

check("response: ok is accepted", ocr.isOkResponse("ok\n"))
check("response: padded ok is accepted", ocr.isOkResponse("  ok  \n"))
check("response: error is rejected", not ocr.isOkResponse("error: window capture is not available\n"))
check("response: empty is rejected", not ocr.isOkResponse(""))
check("response: nil is rejected", not ocr.isOkResponse(nil))

eq("clean: CRLF and trailing whitespace", ocr.cleanText("  hello\r\nworld\n\n"), "hello\nworld")
eq("clean: keeps internal blank lines", ocr.cleanText("a\n\nb\n"), "a\n\nb")
eq("clean: empty input", ocr.cleanText(nil), "")
eq("clean: whitespace only", ocr.cleanText(" \n\t "), "")

eq("count: ascii", ocr.charCount("hello"), 5)
eq("count: unicode", ocr.charCount("héllo"), 5)
eq("count: newlines count as characters", ocr.charCount("a\nb"), 3)

eq("first line: picks first line", ocr.firstLine("  boom  \nstack trace"), "boom")
eq("first line: empty", ocr.firstLine(""), "")
eq("first line: truncates", #ocr.firstLine(string.rep("x", 200)), 160)

check("timeouts: capture is positive", ocr.CAPTURE_TIMEOUT_MS > 0)
eq("timeout: default", ocr.ocrTimeoutSeconds(nil), 300)
eq("timeout: configured value", ocr.ocrTimeoutSeconds(180), 180)
eq("timeout: rounds", ocr.ocrTimeoutSeconds("90.6"), 91)
eq("timeout: clamps low", ocr.ocrTimeoutSeconds(1), 5)
eq("timeout: clamps high", ocr.ocrTimeoutSeconds(99999), 3600)

eq("shell quote: plain", ocr.shellQuote("/tmp/a b.png"), "'/tmp/a b.png'")
eq("shell quote: single quote", ocr.shellQuote("a'b"), "'a'\\''b'")
eq("exit code: parse", ocr.parseExitCode("124\n"), 124)
eq("exit code: invalid", ocr.parseExitCode("no"), nil)
eq("exit code: empty", ocr.parseExitCode(nil), nil)
check(
  "ocr command: timeout and file redirects",
  string.find(
    ocr.buildOcrShellCommand(
      { "indra-ocr", "/tmp/a b.png", "--format", "text" },
      180,
      "/tmp/o",
      "/tmp/e",
      "/tmp/x"
    ),
    "timeout 180 'indra-ocr' '/tmp/a b.png' '--format' 'text' > '/tmp/o' 2> '/tmp/e'; printf '%s' \"$?\" > '/tmp/x'",
    1,
    true
  ) ~= nil
)
check(
  "ocr command: timeout is clamped",
  string.find(
    ocr.buildOcrShellCommand({ "indra-ocr", "/tmp/a.png" }, 1, "/tmp/o", "/tmp/e", "/tmp/x"),
    "timeout 5 ",
    1,
    true
  ) ~= nil
)
check(
  "ocr command: single quotes are escaped",
  string.find(
    ocr.buildOcrShellCommand({ "indra-ocr", "/tmp/a'b.png" }, 60, "/tmp/o", "/tmp/e", "/tmp/x"),
    "'/tmp/a'\\''b.png'",
    1,
    true
  ) ~= nil
)

if failures > 0 then
  error(string.format("%d test(s) failed", failures))
end

print("\nall tests passed")
