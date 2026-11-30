--- @since 26.5.6
--- @sync entry

-- Derived from terrakok/split-tabs.yazi, see LICENSE.
-- A split is two tabs drawn side by side. Any tab can be split and the others stay as they are.

-- Each split is { a = <tab id>, b = <tab id>, focus = 1|2, preview = bool }, `a` is the left pane.
local splits = {}
local saved = nil
local cursor_hidden = false

local function tabIndex(id)
    for i = 1, #cx.tabs do
        if cx.tabs[i].id.value == id then
            return i
        end
    end
end

-- The split a tab belongs to and the indexes of its two tabs.
local function splitFind(id)
    for i = #splits, 1, -1 do
        local split = splits[i]
        local index_a, index_b = tabIndex(split.a), tabIndex(split.b)
        if not index_a or not index_b then
            table.remove(splits, i) -- one of its tabs was closed
        elseif split.a == id or split.b == id then
            return split, index_a, index_b
        end
    end
end

local function splitActive()
    local id = cx.active.id.value
    local split, index_a, index_b = splitFind(id)
    if split then
        split.focus = split.a == id and 1 or 2
    end
    return split, index_a, index_b
end

-- Renders static elements. Needs _id and _area for ui.redraw().
local Overlay = {}
function Overlay:new(id, area, elements)
    return setmetatable({ _id = id, _area = area, _elements = elements or {} }, { __index = self })
end

function Overlay:reflow() return {} end

function Overlay:redraw() return self._elements end

-- Wraps a Current, the pane without the focus doesn't show a cursor.
local Pane = {}
function Pane:new(area, tab, active)
    return setmetatable(
        { _id = active and "current" or "panes-other", _area = area, _active = active, _inner = Current:new(area, tab) },
        { __index = self }
    )
end

function Pane:reflow() return self._inner:reflow() end

function Pane:redraw()
    cursor_hidden = not self._active
    local elements = self._inner:redraw()
    cursor_hidden = false
    return elements
end

local function patchApply()
    if saved then return end

    -- Marker has no reflow(), as a direct child of Tab that breaks Tab:reflow() on resize.
    if not Marker.reflow then
        Marker.reflow = function() return {} end
    end

    saved = {
        tab_layout = Tab.layout,
        tab_build = Tab.build,
        header_cwd = Header.cwd,
        entity_style = Entity.style,
    }

    Tab.layout = function(self)
        local split, index_a, index_b = splitActive()
        if not split then
            self._panes = nil
            return saved.tab_layout(self)
        end
        self._panes = { split = split, left = cx.tabs[index_a], right = cx.tabs[index_b] }

        local area = self._area
        if split.preview then
            local halves = ui.Layout()
                :direction(ui.Layout.VERTICAL)
                :constraints({ ui.Constraint.Fill(1), ui.Constraint.Fill(1) })
                :split(self._area)
            area = halves[1]
            self._panes.preview_area = halves[2]
        end

        self._chunks = ui.Layout()
            :direction(ui.Layout.HORIZONTAL)
            :constraints({ ui.Constraint.Fill(1), ui.Constraint.Fill(1), ui.Constraint.Length(0) })
            :split(area)
    end

    Tab.build = function(self, ...)
        local panes = self._panes
        if not panes then
            return saved.tab_build(self, ...)
        end

        local c = self._chunks
        self._children = {
            Pane:new(c[1]:pad(ui.Pad(0, 0, 0, 1)), panes.left, panes.split.focus == 1),
            Pane:new(c[2]:pad(ui.Pad.x(1)), panes.right, panes.split.focus == 2),
            Marker:new(c[1], panes.left.current),
            Rails:new(c, self._tab),
            Marker:new(c[2], panes.right.current),
        }

        if panes.preview_area then
            -- One row up so the preview shares its top border with the panes.
            local pa = panes.preview_area
            local joined = ui.Rect { x = pa.x, y = math.max(0, pa.y - 1), w = pa.w, h = pa.h + 1 }
            self._children[#self._children + 1] = Overlay:new("panes-border", joined, {
                ui.Border(ui.Edge.ALL):area(joined),
            })
            self._children[#self._children + 1] = Preview:new(joined:pad(ui.Pad(1, 1, 1, 1)), self._tab)
        else
            -- A zero width "preview" keeps yazi from drawing a stale preview over the panes.
            -- The height stays, yazi sizes the file list window from it.
            self._children[#self._children + 1] = Overlay:new("preview",
                ui.Rect { x = 0, y = 0, w = 0, h = self._area.h }, {})
        end
    end

    Header.cwd = function(self)
        local split, index_a, index_b = splitActive()
        if not split then
            return saved.header_cwd(self)
        end

        local w = self._area.w
        local mid = math.max(0, math.floor(w / 2) - 1)

        -- The left path is padded to `mid` columns so the right one starts at the pane border.
        local left = ui.truncate(ya.readable_path(tostring(cx.tabs[index_a].current.cwd)), { max = mid, rtl = true })
        left = left .. string.rep(" ", math.max(0, mid - ui.Line(left):width()))

        local right_max = math.max(0, w - mid - 5 - (self._right_width or 0))
        local right = ui.truncate(ya.readable_path(tostring(cx.tabs[index_b].current.cwd)), { max = right_max, rtl = true })

        local focused = th.tabs.active:patch(ui.Style():bg("reset"))
        local other = th.tabs.inactive:patch(ui.Style():bg("reset"))
        return ui.Line {
            ui.Span(left):style(split.focus == 1 and focused or other),
            ui.Span(" "),
            ui.Span(right):style(split.focus == 2 and focused or other),
        }
    end

    Entity.style = function(self)
        if cursor_hidden then
            return self._file:style() or ui.Style()
        end
        return saved.entity_style(self)
    end

    -- Both panes are watched and kept up to date, yazi only does that for the active tab.
    ps.sub("ind-watch", function(args)
        local split, index_a, index_b = splitActive()
        if not split then
            return args
        end

        args.files = { cx.tabs[index_a].current.file, cx.tabs[index_b].current.file }
        local hovered = cx.active.current.hovered
        if split.preview and hovered and hovered.cha.is_dir then
            args.files[#args.files + 1] = hovered
        end
        return args
    end)

    ps.sub("relay-update-files", function(args)
        local ids = {}
        for _, split in ipairs(splits) do
            local index_a, index_b = tabIndex(split.a), tabIndex(split.b)
            if index_a and index_b then
                ids[#ids + 1] = cx.tabs[index_a].id
                ids[#ids + 1] = cx.tabs[index_b].id
            end
        end
        if #ids == 0 then
            return args
        end

        -- Naming tabs replaces the default of the active one, so it's named as well.
        if not splitFind(cx.active.id.value) then
            ids[#ids + 1] = cx.active.id
        end
        args.tabs = ids
        return args
    end)
end

local function splitToggle()
    local split, index_a, index_b = splitActive()
    if split then
        -- The pane with the focus stays as the tab.
        local closing = split.focus == 1 and index_b or index_a
        for i, s in ipairs(splits) do
            if s == split then
                table.remove(splits, i)
                break
            end
        end
        ya.emit("tab_close", { closing - 1 })
        ui.render()
        return
    end

    patchApply()
    -- The new tab comes right after this one and takes the focus, `adopt` runs once it exists.
    local index = cx.tabs.idx
    ya.emit("tab_create", { cx.active.current.cwd })
    ya.emit("plugin", { "panes", "adopt " .. cx.active.id.value })
    ya.emit("tab_switch", { index - 1 })
end

local function splitAdopt(id)
    local index = tabIndex(id)
    local right = index and cx.tabs[index + 1]
    if not right or splitFind(id) or splitFind(right.id.value) then
        return
    end
    splits[#splits + 1] = { a = id, b = right.id.value, focus = 1, preview = false }
    ui.render()
end

local function paneSwitch()
    local split, index_a, index_b = splitActive()
    if not split then return end
    ya.emit("tab_switch", { (split.focus == 1 and index_b or index_a) - 1 })
end

local function previewToggle()
    local split = splitActive()
    if not split then return end
    split.preview = not split.preview
    ui.render()
    -- A different skip makes yazi reset the preview, that clears a leftover image.
    ya.emit("peek", { split.preview and 0 or 99999 })
end

-- Copies or moves the selection, or the hovered file, into the other pane.
local function paneTransfer(operation)
    local split, index_a, index_b = splitActive()
    if not split then return end

    local source = cx.active
    local urls = {}
    for _, file in pairs(source.selected) do
        urls[#urls + 1] = file.url
    end
    if #urls == 0 and source.current.hovered then
        urls[1] = source.current.hovered.url
    end
    if #urls == 0 then return end

    local target = cx.tabs[split.focus == 1 and index_b or index_a].current.cwd
    ya.async(function(items, cwd, op)
        for _, url in ipairs(items) do
            if url.name then
                ya.task(op, { from = url, to = cwd:join(url.name) }):spawn()
            end
        end
    end, urls, target, operation)
end

-- Moves between tabs, a split counts as one and comes back with the pane that had the focus.
local function tabStep(step)
    local own = splitActive()
    local index = cx.tabs.idx
    for _ = 1, #cx.tabs do
        index = (index - 1 + step) % #cx.tabs + 1
        local split = splitFind(cx.tabs[index].id.value)
        if not split or split ~= own then
            if split then
                index = tabIndex(split.focus == 1 and split.a or split.b)
            end
            ya.emit("tab_switch", { index - 1 })
            return
        end
    end
end

local function entry(_, job)
    local action = job.args[1]
    if action == "toggle" then
        splitToggle()
    elseif action == "adopt" then
        splitAdopt(tonumber(job.args[2]))
    elseif action == "switch" then
        paneSwitch()
    elseif action == "copy" then
        paneTransfer("copy")
    elseif action == "move" then
        paneTransfer("move")
    elseif action == "preview" then
        previewToggle()
    elseif action == "tab-next" then
        tabStep(1)
    elseif action == "tab-prev" then
        tabStep(-1)
    end
end

return { entry = entry }
