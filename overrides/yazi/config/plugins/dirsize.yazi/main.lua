--- @since 26.5.6
--- @sync entry

-- The status bar shows what a hovered directory holds instead of the size of its inode.
-- It's counted in the background, a count is dropped when the cursor moves on.

-- Keyed by url, { size = <bytes>, done = <a count finished> }.
local sizes = {}
local sizes_len = 0
local sizes_max = 4096
local count = nil

-- ui.render() only raises a flag that yazi looks at after an event, a count runs without one.
local function statusRedraw()
    ya.emit("plugin", { "dirsize" })
end

local function sizeCount(url, key)
    -- Scrolling past directories doesn't start a walk for each of them.
    ya.sleep(0.2)

    local it = fs.calc_size(url)
    if not it then return end

    local entry = sizes[key]
    if not entry then
        if sizes_len >= sizes_max then
            sizes, sizes_len = {}, 0
        end
        entry = { size = 0, done = false }
        sizes[key], sizes_len = entry, sizes_len + 1
    end

    local size, last = 0, ya.time()
    while true do
        local next = it:recv()
        if not next then break end
        size = size + next

        -- A size from an earlier count stays up until the new one is complete.
        local now = ya.time()
        if not entry.done and now >= last + 0.1 then
            last, entry.size = now, size
            statusRedraw()
        end
    end

    entry.size, entry.done = size, true
    statusRedraw()
end

local function setup()
    ps.sub("hover", function()
        if count then
            count:abort()
            count = nil
        end

        local hovered = cx.active.current.hovered
        if hovered and hovered.cha.is_dir then
            count = ya.async(sizeCount, hovered.url, tostring(hovered.url))
        end
    end)

    Status.length = function(self)
        local hovered = self._current.hovered
        local text = ya.readable_size(hovered and hovered.cha.len or 0)
        if hovered and hovered.cha.is_dir then
            local entry = sizes[tostring(hovered.url)]
            if not entry then
                text = "…"
            elseif entry.done then
                text = ya.readable_size(entry.size)
            else
                text = ya.readable_size(entry.size) .. "+"
            end
        end

        local style = self:style()
        return ui.Line {
            ui.Span(" " .. text .. " "):style(style.alt),
            ui.Span(th.status.sep_left.close):fg(style.alt:bg()),
        }
    end
end

return { setup = setup, entry = function() ui.render() end }
