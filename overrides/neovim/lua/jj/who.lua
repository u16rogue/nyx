-- `:jj who`: who wrote each line of the buffer, like `jj who <file>`. Toggles per buffer.
-- Right aligned next to the text: the name is on the first line of a run and a bar continues it,
-- yellow for a clanker. The rows are tinted the same way so the eye gets from the text to the name,
-- two strengths taking turns so a run ends where the next one starts.
-- The review of `:jj show` draws its lines with the same marks, without the tint: its rows already
-- have the diff's colours.

local jj = require('jj')

local M = {}

local ns    = vim.api.nvim_create_namespace('jj_who')
local group = vim.api.nvim_create_augroup('jj_who', { clear = true })

local shown = {} -- the buffers `:jj who` is on for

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

local function bufferHide(buf)
    shown[buf] = nil
    vim.api.nvim_clear_autocmds({ group = group, buffer = buf })
    M.marksClear(buf)
end

-- jj reads the disk, so this is the file as it was last written
local function bufferLoad(buf, on_fail)
    local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf))
    if not file then return on_fail('not a file') end
    jj.run({ 'root', '--ignore-working-copy' }, vim.fs.dirname(file), function(res)
        if res.code ~= 0 then return on_fail(res.stderr) end
        local root = vim.uv.fs_realpath(vim.trim(res.stdout)) or vim.trim(res.stdout)
        local path = vim.fs.relpath(root, file)
        if not path then return on_fail('not inside ' .. root) end
        M.linesRead(root, '@', path, true, function(lines, err)
            if not shown[buf] then return end
            if not lines then return on_fail(err) end
            M.marksSet(buf, lines, nil, true)
        end)
    end)
end

function M.toggle()
    local buf = vim.api.nvim_get_current_buf()
    if shown[buf] then return bufferHide(buf) end
    if vim.bo[buf].buftype ~= '' or vim.api.nvim_buf_get_name(buf) == '' then return jj.errorNotify('not a file') end
    -- the lines of an unsaved buffer are not the lines jj knows
    if vim.bo[buf].modified then return jj.errorNotify(vim.fn.expand('%:t') .. ' has unsaved changes') end

    shown[buf] = true
    local function fail(msg)
        bufferHide(buf)
        jj.errorNotify(msg)
    end
    bufferLoad(buf, fail)
    vim.api.nvim_create_autocmd('BufWritePost', { group = group, buffer = buf, callback = function() bufferLoad(buf, fail) end })
    vim.api.nvim_create_autocmd({ 'BufDelete', 'BufWipeout' }, { group = group, buffer = buf, callback = function() shown[buf] = nil end })
end

return M
