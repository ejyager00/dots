-- Left click: start/stop the `t3` Shepherd user service (home-config.scm).
-- Right click: open the web UI.
--
-- State comes from the runtime file t3 writes once it is listening and removes
-- on a clean exit, so polling spawns no processes and a t3 started by hand in
-- a terminal shows up too.

local RUNTIME = "~/.t3/userdata/server-runtime.json"
local START_TIMEOUT = 30 -- seconds

local pending = nil  -- "start" | "stop" while a click is being carried out
local deadline = 0

-- Returns t3's runtime table, or nil when it is not running.
local function server()
  if not noctalia.fileExists(RUNTIME) then
    return nil
  end
  local raw = noctalia.readFile(RUNTIME)
  local info = raw and noctalia.json.decode(raw)
  if type(info) ~= "table" or not info.pid then
    return nil
  end
  -- A crash leaves the file behind; make sure the pid is still a t3.
  local proc = string.format("/proc/%d/comm", info.pid)
  local comm = noctalia.fileExists(proc) and noctalia.readFile(proc)
  if not comm or not string.find(comm, "^t3") then
    return nil
  end
  return info
end

-- The T3 mark, tinted like the bar's other icons: faded when stopped, with a
-- status dot in the `dot` palette color otherwise.
local function show(dot, tooltip)
  local container = barWidget.isVertical() and ui.column or ui.row
  barWidget.render(container({ gap = 4, align = "center" }, {
    ui.image({
      key = "logo", path = "t3.svg", width = 18, height = 11,
      colorize = true, opacity = dot and 1 or 0.45,
    }),
    ui.box({
      key = "dot", width = 5, height = 5, radius = 2.5,
      fill = dot or "primary", visible = dot ~= nil,
    }),
  }))
  barWidget.setTooltip(tooltip)
end

local function refresh()
  local info = server()

  if pending == "start" then
    if info then
      pending = nil
    elseif os.time() > deadline then
      pending = nil
      noctalia.notifyError("t3 did not come up", "See ~/.local/state/shepherd/t3.log")
    end
  end

  if pending then
    show("tertiary", pending == "start" and "t3: starting…" or "t3: stopping…")
  elseif info then
    show("primary", "t3: running at " .. tostring(info.origin)
      .. "\nClick to stop, right-click to open")
  else
    show(nil, "t3: stopped\nClick to start")
  end
end

local function herd(action, done)
  local launched = noctalia.runAsync({ "herd", action, "t3" }, done, 30000)
  if not launched then
    pending = nil
    noctalia.notifyError("t3: could not run herd")
  end
  refresh()
end

function update()
  noctalia.setUpdateInterval(1000)
  refresh()
end

function onClick()
  if pending then
    return
  end

  if server() then
    pending = "stop"
    herd("stop", function(result)
      pending = nil
      local left = server()
      if left then
        -- Not Shepherd's process: leave it to whoever started it.
        noctalia.notifyError("t3 is still running", string.format(
          "pid %d was probably started outside Shepherd; stop it there. %s",
          left.pid, result.stderr))
      end
      refresh()
    end)
  else
    pending = "start"
    deadline = os.time() + START_TIMEOUT
    herd("start", function(result)
      if result.exitCode ~= 0 then
        pending = nil
        noctalia.notifyError("t3 failed to start", result.stderr)
      end
      refresh()
    end)
  end
end

function onRightClick()
  local info = server()
  if info then
    noctalia.runAsync({ "xdg-open", info.origin })
  else
    noctalia.notify("t3 is not running", "Left-click to start it")
  end
end
