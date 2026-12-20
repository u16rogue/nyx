-- `:jj who`: who wrote each line of every file, like `jj who <file>`. One toggle for all of them.
-- Right aligned next to the text: the name is on the first line of a run and a bar continues it,
-- yellow for a clanker. The rows are tinted the same way so the eye gets from the text to the name,
-- two strengths taking turns so a run ends where the next one starts.
-- The review of `:jj show` draws its lines with the same marks, without the tint: its rows already
-- have the diff's colours.

local jj = require('jj')

local M = {}

local ns    = vim.api.nvim_create_namespace('jj_who')
local group = vim.api.nvim_create_augroup('jj_who', { clear = true })

-- `report` is the buffer whose failure is worth telling, `generation` is bumped by every toggle
local state = { on = false, generation = 0 }

-- one line per line of the file: change, commit, whether a clanker wrote it, who (as `jj who` has it)
local template = table.concat({
    'commit.change_id().shortest(8)', 'commit.commit_id()',
    'if(commit.trailers().any(|t| t.key() == "Assisted-by"), '
        .. '"1\\x1f" ++ commit.trailers().filter(|t| t.key() == "Assisted-by").map(|t| t.value()).join(", "), '
        .. '"0\\x1f" ++ commit.author().name())',
}, ' ++ "\\x1f" ++ ') .. ' ++ "\\n"'

-- `path` is relative to `root`. `snapshot` has jj look at the working copy first, only the first
-- jj call of an action should.
function M.linesRead(root, rev, path, snapshot, on_done)
    local args = { 'file', 'annotate', '-r', rev, '-T', template, '--', path }
    if not snapshot then table.insert(args, 3, '--ignore-working-copy') end
    jj.run(args, root, function(res)
        if res.code ~= 0 then return on_done(nil, res.stderr) end
        local lines = {}
        for _, line in ipairs(vim.split(res.stdout, '\n', { plain = true, trimempty = true })) do
            local fields = vim.split(line, '\31', { plain = true })
            table.insert(lines, { change = fields[1], id = fields[2], clanker = fields[3] == '1', who = fields[4] or '' })
        end
        on_done(lines)
    end)
end

function M.marksClear(buf)
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
end

local row_strengths = { JjWho = { 0.09, 0.04 }, JjWhoClanker = { 0.20, 0.13 } }

-- the row groups are the name's colour faded into the background: `<group>Row1` and `<group>Row2`
local function highlightsSet()
    vim.api.nvim_set_hl(0, 'JjWho', { default = true, link = 'Comment' })
    vim.api.nvim_set_hl(0, 'JjWhoClanker', { default = true, link = 'DiagnosticWarn' })
    -- a see-through terminal has no background colour to fade into
    local base = vim.api.nvim_get_hl(0, { name = 'Normal', link = false }).bg or (vim.o.background == 'light' and 0xffffff or 0x1e1e2e)
    for name, strengths in pairs(row_strengths) do
        local color = vim.api.nvim_get_hl(0, { name = name, link = false }).fg or 0x808080
        for turn, strength in ipairs(strengths) do
            local bg = 0
            for shift = 16, 0, -8 do
                local from, to = bit.band(bit.rshift(base, shift), 0xff), bit.band(bit.rshift(color, shift), 0xff)
                bg = bg + bit.lshift(math.floor(from + (to - from) * strength + 0.5), shift)
            end
            vim.api.nvim_set_hl(0, name .. 'Row' .. turn, { default = true, bg = bg })
        end
    end
end

-- `ids` limits it to the lines of those commits, nil is every line. `rows` tints them too.
function M.marksSet(buf, lines, ids, rows)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    highlightsSet()
    M.marksClear(buf)
    local previous
    local turn = 2
    for row = 1, math.min(#lines, vim.api.nvim_buf_line_count(buf)) do
        local line = lines[row]
        local mine = (not ids or ids[line.id]) and line.id or nil
        if mine then
            local name = line.clanker and 'JjWhoClanker' or 'JjWho'
            if mine ~= previous then turn = 3 - turn end
            vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, {
                virt_text = { { mine == previous and '│' or (' %s %s │'):format(line.who, line.change), name } },
                virt_text_pos = 'right_align', hl_mode = 'combine',
                line_hl_group = rows and (name .. 'Row' .. turn) or nil,
            })
        end
        previous = mine
    end
end

-- [[ `:jj who` ]]
-- On or off for every file at once. The buffers are annotated one after the other, a jj call of each
-- snapshots the working copy and parallel snapshots only wait on each other's lock.

local queue   = {} -- buffers waiting to be annotated, in order
local queued  = {} -- the same as a set
local running = false

local function bufferIsFile(buf)
    return vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == '' and vim.api.nvim_buf_get_name(buf) ~= ''
end

-- jj reads the disk, so this is the file as it was last written. `on_done(err)` is called either way.
local function bufferLoad(buf, on_done)
    local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf))
    if not file then return on_done('not a file') end
    local mine = state.generation
    jj.run({ 'root', '--ignore-working-copy' }, vim.fs.dirname(file), function(res)
        if res.code ~= 0 then return on_done(res.stderr) end
        local root = vim.uv.fs_realpath(vim.trim(res.stdout)) or vim.trim(res.stdout)
        local path = vim.fs.relpath(root, file)
        if not path then return on_done('not inside ' .. root) end
        M.linesRead(root, '@', path, true, function(lines, err)
            if not lines then return on_done(err) end
            if state.on and state.generation == mine and bufferIsFile(buf) then M.marksSet(buf, lines, nil, true) end
            on_done()
        end)
    end)
end

local function queuePump()
    if running then return end
    local buf = table.remove(queue, 1)
    if not buf then return end
    queued[buf] = nil
    running = true
    bufferLoad(buf, function(err)
        running = false
        -- only the buffer that was current when it was turned on reports, the others are skipped quietly
        if err and state.report == buf then jj.errorNotify(err) end
        if state.report == buf then state.report = nil end
        queuePump()
    end)
end

local function bufferQueue(buf)
    -- the lines of an unsaved buffer are not the lines jj knows, its next write loads it
    if not state.on or queued[buf] or not bufferIsFile(buf) or vim.bo[buf].modified then return end
    queued[buf] = true
    table.insert(queue, buf)
    queuePump()
end

function M.toggle()
    state.on = not state.on
    state.generation = state.generation + 1
    queue, queued = {}, {}
    vim.api.nvim_clear_autocmds({ group = group })
    if not state.on then
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if bufferIsFile(buf) then M.marksClear(buf) end
        end
        return
    end

    local current = vim.api.nvim_get_current_buf()
    if bufferIsFile(current) and vim.bo[current].modified then
        jj.errorNotify(vim.fn.expand('%:t') .. ' has unsaved changes, it shows once written')
    end
    state.report = current
    bufferQueue(current)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do bufferQueue(buf) end
    vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost' }, {
        group = group,
        callback = function(args) bufferQueue(args.buf) end,
    })
end

return M
