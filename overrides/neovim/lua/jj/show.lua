-- `:jj show [revsets...]`: a read only, side by side review of what changes did, like `jj show`.
-- It is a buffer like any other in the buffer line. The window showing it is split into the file
-- panel, the after side and the before side, and is one window again once something else is shown.
-- The before and after trees are written out by jj itself (`jj diff --tool`), so what is compared
-- is exactly what `jj show` compares, merges and renames included.

local jj  = require('jj')
local who = require('jj.who')

local M = {}

local default_revset = '::@ & mutable()' -- the stack being worked on
local commit_limit  = 100
local diff_jobs_max = 8
local list_width    = { min = 26, max = 46 }

local ns     = vim.api.nvim_create_namespace('jj_review')
local group = vim.api.nvim_create_augroup('jj_review', { clear = true })

local state         -- the open review, nil when there is none
local who_on = true -- outlives a review, toggled with `gw`
local request = 0   -- bumped by every show and close, a callback of an older one gives up

local function optSet(win, name, value)
    vim.api.nvim_set_option_value(name, value, { win = win, scope = 'local' })
end

-- [[ Reading the changes ]]

-- one record per commit, \x1e ends a commit, \x1f a field, \x1c a file and \x1d a file's field
local commit_template = table.concat({
    'change_id.shortest(8)', 'commit_id', 'author.name()', 'author.timestamp().format("%Y-%m-%d %H:%M")', 'description',
    'parents.map(|p| p.change_id().shortest(8)).join(" + ")', -- what the before side is, a merge's parents merged
    'diff.files().map(|f| f.status() ++ "\\x1d" ++ f.source().path() ++ "\\x1d" ++ f.target().path()).join("\\x1c")',
}, ' ++ "\\x1f" ++ ') .. ' ++ "\\x1e"'

local file_template = 'status ++ "\\x1d" ++ source.path() ++ "\\x1d" ++ target.path() ++ "\\x1c"'

local status_letters = { added = 'A', modified = 'M', removed = 'D', renamed = 'R', copied = 'C' }

local function filesParse(out, commit)
    for _, file in ipairs(vim.split(out, '\28', { plain = true, trimempty = true })) do
        local parts = vim.split(file, '\29', { plain = true })
        table.insert(commit.files, { status = parts[1], source = parts[2], target = parts[3], commit = commit })
    end
end

-- `rev` is what jj diffs, `head` what the after side is, `ids` the commits whose lines count as changed
local function commitsParse(out)
    local commits = {}
    for _, record in ipairs(vim.split(out, '\30', { plain = true, trimempty = true })) do
        local fields = vim.split(record, '\31', { plain = true })
        if #fields == 7 then
            local commit = {
                change = fields[1], id = fields[2], rev = fields[2], head = fields[2], ids = { [fields[2]] = true }, author = fields[3], time = fields[4],
                description = vim.split(vim.trim(fields[5]), '\n', { plain = true }),
                parents = fields[6],
                files = {},
            }
            filesParse(fields[7], commit)
            table.insert(commits, commit)
        end
    end
    return commits
end

-- the changes as if they were one: nil unless they are a single stack, jj refuses a set with gaps
local function allRead(root, commits, on_done)
    if #commits < 2 then return on_done() end
    local all = { all = true, change = 'all', head = commits[1].id, ids = {}, files = {} }
    local ids = {}
    local changes = {}
    for _, commit in ipairs(commits) do
        table.insert(ids, commit.id)
        all.ids[commit.id] = true
        changes[commit.change] = true
    end
    -- the stack starts on the parents that are outside of it
    local parents = {}
    for _, commit in ipairs(commits) do
        for _, parent in ipairs(vim.split(commit.parents, ' + ', { plain = true, trimempty = true })) do
            if not changes[parent] and not vim.list_contains(parents, parent) then table.insert(parents, parent) end
        end
    end
    all.parents = table.concat(parents, ' + ')
    all.rev = table.concat(ids, '|')
    jj.run({ 'diff', '--ignore-working-copy', '-r', all.rev, '-T', file_template }, root, function(res)
        if res.code ~= 0 then return on_done() end
        filesParse(res.stdout, all)
        on_done(#all.files > 0 and all or nil)
    end)
end

-- has jj copy every commit's before and after tree to `<dir>/<n>/{left,right}`
local function treesWrite(root, dir, commits, on_done)
    local next_commit, running, failure = 1, 0, nil
    local function pump()
        while running < diff_jobs_max and next_commit <= #commits do
            local commit = commits[next_commit]
            commit.dir = dir .. '/' .. next_commit
            vim.fn.mkdir(commit.dir, 'p')
            next_commit, running = next_commit + 1, running + 1
            jj.run({
                'diff', '--ignore-working-copy', '-r', commit.rev, '--tool', 'nvim-review',
                '--config', 'merge-tools.nvim-review.program="cp"',
                '--config', 'merge-tools.nvim-review.diff-args=["-r", "$left", "$right", ' .. vim.json.encode(commit.dir) .. ']',
            }, root, function(res)
                running = running - 1
                if res.code ~= 0 then failure = failure or res.stderr end
                if running == 0 and next_commit > #commits then on_done(failure) else pump() end
            end)
        end
    end
    if #commits == 0 then on_done() else pump() end
end

-- [[ The review ]]

local function sideCreate(file, name, path)
    local buf = vim.api.nvim_create_buf(false, true)
    local stat = file and vim.uv.fs_lstat(file)
    local lines, text = {}, false
    if stat and stat.type == 'link' then
        lines = { '-> ' .. (vim.uv.fs_readlink(file) or '?') }
    elseif stat and stat.type == 'file' then
        local handle = io.open(file, 'rb')
        local data = handle and handle:read('*a') or ''
        if handle then handle:close() end
        if data:sub(1, 8000):find('\0', 1, true) then
            lines = { ('(binary, %d bytes)'):format(#data) }
        else
            text = true
            lines = vim.split(data, '\n', { plain = true })
            if lines[#lines] == '' then table.remove(lines) end
        end
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    pcall(vim.api.nvim_buf_set_name, buf, name)
    local filetype = text and vim.filetype.match({ buf = buf, filename = path })
    if filetype then vim.bo[buf].filetype = filetype end
    return buf, text
end

-- [[ Who ]]
-- On the after side, only the lines that come from the changes under review (lua/jj/who.lua).

local function whoApply(st, index)
    local sides = st.sides[index]
    if not sides then return end
    if who_on and st.who[index] then
        who.marksSet(sides.after, st.who[index], st.entries[index].commit.ids)
    else
        who.marksClear(sides.after)
    end
end

local function whoLoad(st, index)
    local entry = st.entries[index]
    who.linesRead(st.root, entry.commit.head, entry.target, false, function(lines)
        if state ~= st or not lines then return end
        st.who[index] = lines
        whoApply(st, index)
    end)
end

local function whoToggle()
    who_on = not who_on
    if not state then return end
    for index in pairs(state.sides) do whoApply(state, index) end
end

local function winbarText(text)
    return ' ' .. text:gsub('%%', '%%%%')
end

local entryShow, entryStep, fileOpen

-- `owned`: a diff pane, the buffer keys in init.lua act on the file panel from it
local function bufferMap(st, buf, owned)
    st.bufs[buf] = true
    if owned then vim.b[buf].buffer_owner = st.list_buf end
    local function map(lhs, rhs, desc)
        vim.keymap.set('n', lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = desc })
    end
    map('q',  M.close,                     'Close the review')
    map(']f', function() entryStep(1) end,  'Next changed file')
    map('[f', function() entryStep(-1) end, 'Previous changed file')
    map('gf', function() fileOpen() end,    'Open the file in place of the review')
    map('gw', whoToggle,                    'Toggle who wrote the lines')
end

-- `again` redraws the entry that is already the current one, after the panes were made anew
entryShow = function(index, again)
    local st = state
    if not st or not st.expanded or not st.entries[index] or (index == st.current and not again) then return end
    local entry = st.entries[index]
    st.current = index

    local sides = st.sides[index]
    if not sides then
        local before = entry.status ~= 'added' and entry.commit.dir .. '/left/' .. entry.source
        local after  = entry.status ~= 'removed' and entry.commit.dir .. '/right/' .. entry.target
        local after_buf, after_text = sideCreate(after, ('jj://%s/%s'):format(entry.commit.change, entry.target), entry.target)
        sides = { after = after_buf, before = sideCreate(before, ('jj://%s-/%s'):format(entry.commit.change, entry.source), entry.source) }
        st.sides[index] = sides
        for _, buf in pairs(sides) do bufferMap(st, buf, true) end
        if after_text then whoLoad(st, index) end
    end

    local bars = {
        after  = (entry.status == 'removed' and '(removed)' or entry.target) .. '  ·  ' .. entry.commit.change,
        before = (entry.status == 'added' and '(not there)' or entry.source) .. '  ·  before: ' .. entry.commit.parents,
    }
    for side, win in pairs({ after = st.after_win, before = st.before_win }) do
        vim.api.nvim_win_call(win, function() vim.cmd('diffoff') end)
        vim.api.nvim_win_set_buf(win, sides[side])
        vim.api.nvim_win_call(win, function() vim.cmd('diffthis') end)
        optSet(win, 'foldcolumn', '0')
        optSet(win, 'signcolumn', 'no')
        optSet(win, 'relativenumber', false)
        optSet(win, 'winbar', winbarText(bars[side]))
    end
    -- start on the first change instead of the top of the file
    vim.api.nvim_win_call(entry.status == 'removed' and st.before_win or st.after_win, function()
        vim.cmd('normal! gg')
        if vim.fn.diff_hlID(1, 1) == 0 and vim.fn.diff_filler(1) == 0 then vim.cmd('silent! normal! ]c') end
        vim.cmd('silent! normal! zz')
    end)

    vim.api.nvim_buf_clear_namespace(st.list_buf, st.mark_ns, 0, -1)
    vim.api.nvim_buf_set_extmark(st.list_buf, st.mark_ns, entry.line - 1, 0, { sign_text = '▸', sign_hl_group = 'Special', line_hl_group = 'CursorLine' })
    if vim.api.nvim_win_get_cursor(st.list_win)[1] ~= entry.line then
        vim.api.nvim_win_set_cursor(st.list_win, { entry.line, 0 })
    end
end

entryStep = function(step)
    local st = state
    if not st or #st.entries == 0 then return end
    local index = math.min(math.max((st.current or 0) + step, 1), #st.entries)
    if index == st.current then
        vim.notify(step > 0 and 'jj: last file' or 'jj: first file')
    end
    entryShow(index)
end

-- the file takes the review's place, the review stays in the buffer line to come back to
fileOpen = function()
    local st = state
    local entry = st and st.expanded and st.entries[st.current]
    if not entry then return end
    local path = st.root .. '/' .. entry.target
    if entry.status == 'removed' or vim.fn.filereadable(path) == 0 then
        vim.notify('jj: ' .. entry.target .. ' is not in the working copy')
        return
    end
    local line = vim.api.nvim_win_get_cursor(st.after_win)[1]
    vim.api.nvim_set_current_win(st.list_win)
    vim.cmd.edit(vim.fn.fnameescape(path))
    pcall(vim.api.nvim_win_set_cursor, 0, { line, 0 })
end

local function listRender(st)
    local lines, marks, width = {}, {}, 0
    local function add(text, ...)
        table.insert(lines, text)
        width = math.max(width, vim.fn.strdisplaywidth(text))
        for _, mark in ipairs({ ... }) do table.insert(marks, { #lines - 1, mark[1], mark[2], mark[3] }) end
    end
    for index, commit in ipairs(st.groups) do
        if index > 1 then add('') end
        if commit.all then
            add('all', { 0, -1, 'Special' })
            add(('%s..%s as one'):format(st.commits[#st.commits].change, st.commits[1].change), { 0, -1, 'Comment' })
        else
            add(('%s %s'):format(commit.change, commit.id:sub(1, 8)), { 0, #commit.change, 'Special' }, { #commit.change + 1, -1, 'Comment' })
            add(('%s  %s'):format(commit.author, commit.time), { 0, -1, 'Comment' })
            for _, text in ipairs(commit.description) do
                add(text == '' and #commit.description == 1 and '(no description set)' or text, { 0, -1, 'Title' })
            end
        end
        if #commit.files == 0 then add('(no changes)', { 0, -1, 'Comment' }) end
        for _, file in ipairs(commit.files) do
            -- the name first, a narrow panel cuts the end off
            local name = vim.fs.basename(file.target)
            local rest = vim.fs.dirname(file.target)
            rest = rest == '.' and '' or rest .. '/'
            if file.source ~= file.target then rest = rest .. ' ← ' .. file.source end
            local letter = status_letters[file.status] or '?'
            add(('%s %s  %s'):format(letter, name, rest),
                { 0, 1, letter == 'A' and 'Added' or letter == 'D' and 'Removed' or 'Changed' },
                { 2 + #name, -1, 'Comment' })
            table.insert(st.entries, file)
            file.line = #lines
            st.line_entries[#lines] = #st.entries
        end
    end

    vim.api.nvim_buf_set_lines(st.list_buf, 0, -1, false, lines)
    vim.bo[st.list_buf].modifiable = false
    for _, mark in ipairs(marks) do
        local end_col = mark[3] == -1 and #lines[mark[1] + 1] or mark[3]
        vim.api.nvim_buf_set_extmark(st.list_buf, ns, mark[1], mark[2], { end_col = end_col, hl_group = mark[4] })
    end
    return math.min(math.max(width + 3, list_width.min), list_width.max)
end

-- [[ The layout ]]
-- The review is the file panel's buffer. A window showing it is split into the three panes,
-- and they fold back into one window as soon as something else is shown in any of them.

-- `win` already shows the file panel, the two diff panes are split off its right
local function layoutExpand(st, win)
    local total = vim.api.nvim_win_get_width(win)
    st.list_win   = win
    st.after_win  = vim.api.nvim_open_win(st.blank_buf, false, { split = 'right', win = win })
    st.before_win = vim.api.nvim_open_win(st.blank_buf, false, { split = 'right', win = st.after_win })
    st.expanded   = true

    for name, value in pairs({
        number = false, relativenumber = false, signcolumn = 'yes:1', wrap = false, list = false,
        cursorline = true, cursorlineopt = 'line', winfixwidth = true, foldcolumn = '0',
        winbar = winbarText(('%d change%s'):format(#st.commits, #st.commits == 1 and '' or 's')),
    }) do optSet(win, name, value) end
    -- only the window that was split is divided, the rest of the layout keeps its sizes
    local list = math.min(st.list_width, math.floor(total / 3))
    vim.api.nvim_win_set_width(st.before_win, math.floor((total - list - 2) / 2))
    vim.api.nvim_win_set_width(win, list)

    if #st.entries > 0 then entryShow(st.current or 1, true) end
end

-- `keep` is the pane that goes on as an ordinary window, the others are closed
local function layoutCollapse(st, keep)
    st.expanded = false
    local wins = { st.before_win, st.after_win, st.list_win }
    if keep and vim.list_contains(wins, vim.api.nvim_get_current_win()) then vim.api.nvim_set_current_win(keep) end
    for _, win in ipairs(wins) do
        if win ~= keep and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
    if keep and vim.api.nvim_win_is_valid(keep) then
        vim.api.nvim_win_call(keep, function() vim.cmd('diffoff') end)
        optSet(keep, 'winbar', '')
        optSet(keep, 'winfixwidth', false)
    end
end

-- the pane showing something that isn't the review's, nil when there is none
local function paneForeign(st)
    for _, win in ipairs({ st.list_win, st.after_win, st.before_win }) do
        if vim.api.nvim_win_is_valid(win) and not st.bufs[vim.api.nvim_win_get_buf(win)] then return win end
    end
end

local function layoutSync(st)
    if state ~= st then return end
    if st.expanded then
        local foreign = paneForeign(st)
        local moved = vim.api.nvim_win_is_valid(st.list_win) and vim.api.nvim_win_get_buf(st.list_win) ~= st.list_buf
        if foreign or moved then layoutCollapse(st, foreign) end
    end
    if not st.expanded then
        local win = vim.fn.bufwinid(st.list_buf)
        if win ~= -1 then layoutExpand(st, win) end
    end
end

-- a window that holds a file, the file tree and its like are not split
local function winPick()
    local current = vim.api.nvim_get_current_win()
    if vim.bo[vim.api.nvim_win_get_buf(current)].buftype == '' then return current end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].buftype == '' and vim.api.nvim_win_get_config(win).relative == '' then return win end
    end
    return current
end

local function reviewOpen(root, dir, commits, groups)
    local win = winPick()
    local st = {
        root = root, dir = dir, commits = commits, groups = groups,
        entries = {}, line_entries = {}, sides = {}, who = {}, bufs = {}, expanded = false,
        mark_ns = vim.api.nvim_create_namespace('jj_review_current'),
        origin_buf = vim.api.nvim_win_get_buf(win),
        list_buf  = vim.api.nvim_create_buf(true, true), -- listed, it is the review in the buffer line
        blank_buf = vim.api.nvim_create_buf(false, true),
    }
    state = st
    vim.bo[st.list_buf].filetype = 'jjreview'
    pcall(vim.api.nvim_buf_set_name, st.list_buf, 'jj://show')
    st.list_width = listRender(st)
    vim.bo[st.blank_buf].modifiable = false
    bufferMap(st, st.list_buf)
    bufferMap(st, st.blank_buf, true)
    vim.keymap.set('n', '<CR>', function()
        if state ~= st or not st.expanded or not st.line_entries[vim.api.nvim_win_get_cursor(0)[1]] then return end
        fileOpen()
    end, { buffer = st.list_buf, silent = true, desc = 'Open the file under the cursor' })

    vim.api.nvim_create_autocmd('CursorMoved', {
        group = group, buffer = st.list_buf,
        callback = function()
            if state ~= st or not st.expanded or vim.api.nvim_get_current_win() ~= st.list_win then return end
            local index = st.line_entries[vim.api.nvim_win_get_cursor(st.list_win)[1]]
            if index then entryShow(index) end
        end,
    })
    -- any buffer landing in a window can be the review showing up or something taking a pane
    vim.api.nvim_create_autocmd('BufWinEnter', {
        group = group,
        callback = function() vim.schedule(function() layoutSync(st) end) end,
    })
    -- the three panes are one thing, closing any of them closes the review
    vim.api.nvim_create_autocmd('WinClosed', {
        group = group,
        callback = function(args)
            local closed = tonumber(args.match)
            if state == st and st.expanded and (closed == st.list_win or closed == st.after_win or closed == st.before_win) then
                vim.schedule(function() if state == st then M.close() end end)
            end
        end,
    })
    -- and so does deleting any of its buffers
    vim.api.nvim_create_autocmd('BufUnload', {
        group = group,
        callback = function(args)
            if state == st and st.bufs[args.buf] then
                vim.schedule(function() if state == st then M.close() end end)
            end
        end,
    })

    vim.api.nvim_win_set_buf(win, st.list_buf)
    vim.api.nvim_set_current_win(win)
    layoutSync(st)
end

-- [[ Entry points ]]

function M.close()
    local st = state
    request = request + 1
    if not st then return end
    state = nil
    vim.api.nvim_clear_autocmds({ group = group })
    if st.expanded then
        local keep = paneForeign(st)
        if not keep then
            -- the panes go back to being the one window they were split from
            for _, win in ipairs({ st.list_win, st.after_win, st.before_win }) do
                if not keep and vim.api.nvim_win_is_valid(win) then keep = win end
            end
            local buf = vim.api.nvim_buf_is_valid(st.origin_buf) and st.origin_buf or nil
            for _, other in ipairs(vim.api.nvim_list_bufs()) do
                if not buf and vim.bo[other].buflisted and not st.bufs[other] then buf = other end
            end
            if keep then vim.api.nvim_win_set_buf(keep, buf or vim.api.nvim_create_buf(true, false)) end
        end
        layoutCollapse(st, keep)
    end
    for buf in pairs(st.bufs) do
        if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    end
    vim.fs.rm(st.dir, { recursive = true, force = true })
end

function M.show(revsets)
    -- an open review stays until the new one is ready, a mistyped revset doesn't cost it
    request = request + 1
    local mine = request
    local revset = #revsets == 0 and default_revset or '(' .. table.concat(revsets, ') | (') .. ')'
    local cwd = vim.fn.getcwd()

    jj.run({ 'log', '--no-graph', '--limit', tostring(commit_limit), '-r', revset, '-T', commit_template }, cwd, function(log)
        if mine ~= request then return end
        if log.code ~= 0 then return jj.errorNotify(log.stderr) end
        local commits = commitsParse(log.stdout)
        if #commits == 0 then return vim.notify('jj: no changes in ' .. revset) end
        if #commits == commit_limit then vim.notify(('jj: only the first %d changes are shown'):format(commit_limit), vim.log.levels.WARN) end

        jj.run({ 'root', '--ignore-working-copy' }, cwd, function(root)
            if mine ~= request then return end
            if root.code ~= 0 then return jj.errorNotify(root.stderr) end
            local root_dir = vim.trim(root.stdout)
            allRead(root_dir, commits, function(all)
                if mine ~= request then return end
                local groups = vim.list_extend({ all }, commits)
                local dir = vim.fn.tempname()
                treesWrite(root_dir, dir, groups, function(failure)
                    if mine ~= request or failure then
                        vim.fs.rm(dir, { recursive = true, force = true })
                        if mine == request then jj.errorNotify(failure) end
                        return
                    end
                    M.close()
                    reviewOpen(root_dir, dir, commits, groups)
                end)
            end)
        end)
    end)
end

return M
