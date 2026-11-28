-- `:jj show [revsets...]`: a read only, side by side review of what changes did, like `jj show`.
-- It lives in its own tab on top of the session and takes everything it made with it when closed.
-- The before and after trees are written out by jj itself (`jj diff --tool`), so what is compared
-- is exactly what `jj show` compares, merges and renames included.

local M = {}

local default_revset = '::@ & mutable()' -- the stack being worked on
local commit_limit  = 100
local diff_jobs_max = 8
local list_width    = { min = 26, max = 46 }

local ns     = vim.api.nvim_create_namespace('jj_review')
local who_ns = vim.api.nvim_create_namespace('jj_review_who')
local group = vim.api.nvim_create_augroup('jj_review', { clear = true })

local state         -- the open review, nil when there is none
local who_on = true -- outlives a review, toggled with `gw`
local request = 0   -- bumped by every show and close, a callback of an older one gives up

local function errorNotify(msg)
    vim.notify('jj: ' .. vim.trim(msg), vim.log.levels.ERROR)
end

local function jjRun(args, cwd, on_done)
    local cmd = vim.list_extend({ 'jj', '--no-pager', '--color=never' }, args)
    local ok, err = pcall(vim.system, cmd, { cwd = cwd, text = true }, function(res)
        vim.schedule(function() on_done(res) end)
    end)
    if not ok then on_done({ code = 1, stdout = '', stderr = tostring(err) }) end
end

local function optSet(win, name, value)
    vim.api.nvim_set_option_value(name, value, { win = win, scope = 'local' })
end

-- [[ Reading the changes ]]

-- one record per commit, \x1e ends a commit, \x1f a field, \x1c a file and \x1d a file's field
local commit_template = table.concat({
    'change_id.shortest(8)', 'commit_id', 'author.name()', 'author.timestamp().format("%Y-%m-%d %H:%M")', 'description',
    'diff.files().map(|f| f.status() ++ "\\x1d" ++ f.source().path() ++ "\\x1d" ++ f.target().path()).join("\\x1c")',
}, ' ++ "\\x1f" ++ ') .. ' ++ "\\x1e"'

local file_template = 'status ++ "\\x1d" ++ source.path() ++ "\\x1d" ++ target.path() ++ "\\x1c"'

-- one line per line of the file: change, commit, whether a clanker wrote it, who (as `jj who` has it)
local who_template = table.concat({
    'commit.change_id().shortest(8)', 'commit.commit_id()',
    'if(commit.trailers().any(|t| t.key() == "Assisted-by"), '
        .. '"1\\x1f" ++ commit.trailers().filter(|t| t.key() == "Assisted-by").map(|t| t.value()).join(", "), '
        .. '"0\\x1f" ++ commit.author().name())',
}, ' ++ "\\x1f" ++ ') .. ' ++ "\\n"'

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
        if #fields == 6 then
            local commit = {
                change = fields[1], id = fields[2], rev = fields[2], head = fields[2], ids = { [fields[2]] = true }, author = fields[3], time = fields[4],
                description = vim.split(vim.trim(fields[5]), '\n', { plain = true }),
                files = {},
            }
            filesParse(fields[6], commit)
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
    for _, commit in ipairs(commits) do
        table.insert(ids, commit.id)
        all.ids[commit.id] = true
    end
    all.rev = table.concat(ids, '|')
    jjRun({ 'diff', '--ignore-working-copy', '-r', all.rev, '-T', file_template }, root, function(res)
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
            jjRun({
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

-- [[ The review tab ]]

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
-- Right aligned on the after side, on the lines that come from the changes under review. The name
-- is on the first line of a run and a bar continues it, yellow for a clanker like `jj who`.

local function whoApply(st, index)
    local sides = st.sides[index]
    if not sides or not vim.api.nvim_buf_is_valid(sides[2]) then return end
    vim.api.nvim_buf_clear_namespace(sides[2], who_ns, 0, -1)
    local lines = st.who[index]
    if not who_on or not lines then return end
    local ids = st.entries[index].commit.ids
    local previous
    for row = 1, math.min(#lines, vim.api.nvim_buf_line_count(sides[2])) do
        local line = lines[row]
        local mine = ids[line.id] and line.id or nil
        if mine then
            vim.api.nvim_buf_set_extmark(sides[2], who_ns, row - 1, 0, {
                virt_text = { { mine == previous and '│' or (' %s %s │'):format(line.who, line.change), line.clanker and 'JjWhoClanker' or 'JjWho' } },
                virt_text_pos = 'right_align', hl_mode = 'combine',
            })
        end
        previous = mine
    end
end

local function whoLoad(st, index)
    local entry = st.entries[index]
    jjRun({ 'file', 'annotate', '--ignore-working-copy', '-r', entry.commit.head, '-T', who_template, '--', entry.target }, st.root, function(res)
        if state ~= st or res.code ~= 0 then return end
        local lines = {}
        for _, line in ipairs(vim.split(res.stdout, '\n', { plain = true, trimempty = true })) do
            local fields = vim.split(line, '\31', { plain = true })
            table.insert(lines, { change = fields[1], id = fields[2], clanker = fields[3] == '1', who = fields[4] or '' })
        end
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

local function bufferMap(buf)
    local function map(lhs, rhs, desc)
        vim.keymap.set('n', lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = desc })
    end
    map('q',  M.close,                     'Close the review')
    map(']f', function() entryStep(1) end,  'Next changed file')
    map('[f', function() entryStep(-1) end, 'Previous changed file')
    map('gf', function() fileOpen() end,    'Open the file in the session')
    map('gw', whoToggle,                    'Toggle who wrote the lines')
end

entryShow = function(index)
    local st = state
    if not st or index == st.current or not st.entries[index] then return end
    local entry = st.entries[index]
    st.current = index

    local sides = st.sides[index]
    if not sides then
        local before = entry.status ~= 'added' and entry.commit.dir .. '/left/' .. entry.source
        local after  = entry.status ~= 'removed' and entry.commit.dir .. '/right/' .. entry.target
        local after_buf, after_text = sideCreate(after, ('jj://%s/%s'):format(entry.commit.change, entry.target), entry.target)
        sides = { sideCreate(before, ('jj://%s-/%s'):format(entry.commit.change, entry.source), entry.source), after_buf }
        st.sides[index] = sides
        for _, buf in ipairs(sides) do bufferMap(buf) end
        if after_text then whoLoad(st, index) end
    end

    local bars = {
        (entry.status == 'added' and '(not there)' or entry.source) .. '  ·  before',
        (entry.status == 'removed' and '(removed)' or entry.target) .. '  ·  ' .. entry.commit.change,
    }
    for side, win in ipairs({ st.left_win, st.right_win }) do
        vim.api.nvim_win_call(win, function() vim.cmd('diffoff') end)
        vim.api.nvim_win_set_buf(win, sides[side])
        vim.api.nvim_win_call(win, function() vim.cmd('diffthis') end)
        optSet(win, 'foldcolumn', '0')
        optSet(win, 'signcolumn', 'no')
        optSet(win, 'relativenumber', false)
        optSet(win, 'winbar', winbarText(bars[side]))
    end
    -- start on the first change instead of the top of the file
    vim.api.nvim_win_call(entry.status == 'removed' and st.left_win or st.right_win, function()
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

fileOpen = function()
    local st = state
    local entry = st and st.entries[st.current]
    if not entry then return end
    local path = st.root .. '/' .. entry.target
    if entry.status == 'removed' or vim.fn.filereadable(path) == 0 then
        vim.notify('jj: ' .. entry.target .. ' is not in the working copy')
        return
    end
    local line = vim.api.nvim_win_get_cursor(st.right_win)[1]
    M.close()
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

local function reviewOpen(root, dir, commits, groups)
    vim.api.nvim_set_hl(0, 'JjWho', { default = true, link = 'Comment' })
    vim.api.nvim_set_hl(0, 'JjWhoClanker', { default = true, link = 'DiagnosticWarn' })
    local st = {
        root = root, dir = dir, commits = commits, groups = groups,
        entries = {}, line_entries = {}, sides = {}, who = {},
        mark_ns = vim.api.nvim_create_namespace('jj_review_current'),
        origin_tab = vim.api.nvim_get_current_tabpage(),
        showtabline = vim.o.showtabline,
        list_buf = vim.api.nvim_create_buf(false, true),
    }
    state = st
    vim.bo[st.list_buf].filetype = 'jjreview'
    pcall(vim.api.nvim_buf_set_name, st.list_buf, 'jj://show')
    local width = listRender(st)
    bufferMap(st.list_buf)
    vim.keymap.set('n', '<CR>', function()
        if state and state.current then vim.api.nvim_set_current_win(state.right_win) end
    end, { buffer = st.list_buf, silent = true, desc = 'Go to the diff' })

    vim.cmd('tab sbuffer ' .. st.list_buf)
    st.tab = vim.api.nvim_get_current_tabpage()
    st.list_win = vim.api.nvim_get_current_win()
    st.blank_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[st.blank_buf].modifiable = false
    bufferMap(st.blank_buf)
    vim.cmd('rightbelow vertical sbuffer ' .. st.blank_buf)
    st.left_win = vim.api.nvim_get_current_win()
    vim.cmd('rightbelow vertical sbuffer ' .. st.blank_buf)
    st.right_win = vim.api.nvim_get_current_win()

    for name, value in pairs({
        number = false, relativenumber = false, signcolumn = 'yes:1', wrap = false, list = false,
        cursorline = true, cursorlineopt = 'line', winfixwidth = true, foldcolumn = '0',
        winbar = winbarText(('%d change%s'):format(#commits, #commits == 1 and '' or 's')),
    }) do optSet(st.list_win, name, value) end
    vim.api.nvim_win_set_width(st.list_win, width)
    vim.cmd('wincmd =')
    vim.api.nvim_set_current_win(st.list_win)
    -- the session's buffers have no business in here
    vim.o.showtabline = 0

    vim.api.nvim_create_autocmd('CursorMoved', {
        group = group, buffer = st.list_buf,
        callback = function()
            if state ~= st then return end
            local index = st.line_entries[vim.api.nvim_win_get_cursor(st.list_win)[1]]
            if index then entryShow(index) end
        end,
    })
    vim.api.nvim_create_autocmd('TabEnter', {
        group = group,
        callback = function()
            if state ~= st then return end
            vim.o.showtabline = vim.api.nvim_get_current_tabpage() == st.tab and 0 or st.showtabline
        end,
    })
    -- the three windows are one thing, closing any of them closes the review
    vim.api.nvim_create_autocmd('WinClosed', {
        group = group,
        callback = function(args)
            local win = tonumber(args.match)
            if state == st and (win == st.list_win or win == st.left_win or win == st.right_win) then
                vim.schedule(function() if state == st then M.close() end end)
            end
        end,
    })

    if #st.entries > 0 then entryShow(1) end
end

-- [[ Entry points ]]

function M.close()
    local st = state
    request = request + 1
    if not st then return end
    state = nil
    vim.api.nvim_clear_autocmds({ group = group })
    vim.o.showtabline = st.showtabline
    if vim.api.nvim_tabpage_is_valid(st.tab) then
        if #vim.api.nvim_list_tabpages() == 1 then vim.cmd('tabnew') end
        pcall(vim.cmd.tabclose, vim.api.nvim_tabpage_get_number(st.tab))
    end
    if vim.api.nvim_tabpage_is_valid(st.origin_tab) then vim.api.nvim_set_current_tabpage(st.origin_tab) end
    local bufs = { st.list_buf, st.blank_buf }
    for _, sides in pairs(st.sides) do vim.list_extend(bufs, sides) end
    for _, buf in ipairs(bufs) do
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

    jjRun({ 'log', '--no-graph', '--limit', tostring(commit_limit), '-r', revset, '-T', commit_template }, cwd, function(log)
        if mine ~= request then return end
        if log.code ~= 0 then return errorNotify(log.stderr) end
        local commits = commitsParse(log.stdout)
        if #commits == 0 then return vim.notify('jj: no changes in ' .. revset) end
        if #commits == commit_limit then vim.notify(('jj: only the first %d changes are shown'):format(commit_limit), vim.log.levels.WARN) end

        jjRun({ 'root', '--ignore-working-copy' }, cwd, function(root)
            if mine ~= request then return end
            if root.code ~= 0 then return errorNotify(root.stderr) end
            local root_dir = vim.trim(root.stdout)
            allRead(root_dir, commits, function(all)
                if mine ~= request then return end
                local groups = vim.list_extend({ all }, commits)
                local dir = vim.fn.tempname()
                treesWrite(root_dir, dir, groups, function(failure)
                    if mine ~= request or failure then
                        vim.fs.rm(dir, { recursive = true, force = true })
                        if mine == request then errorNotify(failure) end
                        return
                    end
                    M.close()
                    reviewOpen(root_dir, dir, commits, groups)
                end)
            end)
        end)
    end)
end

function M.command(opts)
    local args = vim.list_slice(opts.fargs, 2)
    if opts.fargs[1] ~= 'show' then
        return errorNotify('usage: jj show [revsets...]')
    end
    M.show(args)
end

function M.complete(lead, line, pos)
    local words = vim.split(line:sub(1, pos), '%s+', { trimempty = true })
    if lead ~= '' then table.remove(words) end
    local candidates = { 'show' }
    if #words > 1 then
        candidates = { '@', '@-' }
        local ok, job = pcall(vim.system, { 'jj', '--no-pager', '--color=never', 'bookmark', 'list', '--ignore-working-copy', '-T', 'name ++ "\\n"' }, { text = true })
        local res = ok and job:wait(1000)
        if res and res.code == 0 then
            for _, name in ipairs(vim.split(res.stdout, '\n', { trimempty = true })) do
                if not vim.list_contains(candidates, name) then table.insert(candidates, name) end
            end
        end
    end
    return vim.tbl_filter(function(candidate) return vim.startswith(candidate, lead) end, candidates)
end

return M
