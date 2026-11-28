-- `:'<,'>jj squash [change]`: moves what `@` changed on the selected lines into a change below it.
-- jj does the moving. `jj squash --tool` asks a diff editor what to take, here the editor is `cp`
-- putting down a file prepared in advance: the parent's version plus the selection.
-- It is all or nothing, a squash that leaves a conflict behind is taken back.

local jj = require('jj')

local M = {}

local function piecesSplit(text)
    local pieces = {}
    for piece in text:gmatch('[^\n]*\n?') do
        if piece ~= '' then table.insert(pieces, piece) end
    end
    return pieces
end

-- `before` with only the changes on lines `first..last` of `after`, nil when there are none.
-- An added line moves when it is selected. Removed lines can't be selected, they go along when the
-- selection touches what replaced them, or the lines on both sides when nothing did.
function M.selectionApply(before, after, first, last)
    local before_pieces, after_pieces = piecesSplit(before), piecesSplit(after)
    local hunks = vim.text.diff(before, after, { result_type = 'indices', linematch = 60 })
    local out, before_next, taken = {}, 1, 0
    ---@cast hunks integer[][]
    for _, hunk in ipairs(hunks) do
        local before_start, before_count, after_start, after_count = hunk[1], hunk[2], hunk[3], hunk[4]
        -- a hunk without lines on a side sits after the line it names
        local before_first = before_count == 0 and before_start + 1 or before_start
        for i = before_next, before_first - 1 do table.insert(out, before_pieces[i]) end
        before_next = before_first

        local take_first, take_last = math.max(after_start, first), math.min(after_start + after_count - 1, last)
        local touched = take_first <= take_last
        if after_count == 0 then
            local function selected(line) return line < 1 or line > #after_pieces or (first <= line and line <= last) end
            touched = selected(after_start) and selected(after_start + 1)
        end
        if touched then
            for i = take_first, take_last do table.insert(out, after_pieces[i]) end
            before_next = before_first + before_count
            taken = taken + 1
        end
    end
    for i = before_next, #before_pieces do table.insert(out, before_pieces[i]) end
    if taken == 0 then return nil end
    return table.concat(out)
end

local function changesConflicted(root, change, on_done)
    jj.run({ 'log', '--ignore-working-copy', '--no-graph', '-r', change .. ':: & conflicts()', '-T', 'change_id.shortest(8) ++ "\\n"' }, root, function(res)
        local changes = {}
        for _, id in ipairs(vim.split(res.stdout, '\n', { trimempty = true })) do changes[id] = true end
        on_done(changes)
    end)
end

local function squashRun(root, path, first, last, target)
    local fileset = 'root-file:' .. vim.json.encode(path)
    local function fail(res) jj.errorNotify(res.stderr ~= '' and res.stderr or res.stdout) end

    -- the first jj call snapshots the working copy, the ones after read that snapshot
    jj.run({ 'log', '--no-graph', '-r', 'exactly(' .. target .. ', 1) & ::@-', '-T', 'change_id ++ "\\x1f" ++ change_id.shortest(8)' }, root, function(log)
        if log.code ~= 0 then return fail(log) end
        local change, change_short = unpack(vim.split(log.stdout, '\31', { plain = true }))
        if not change_short then return jj.errorNotify(target .. ' is not a change below @') end

        jj.run({ 'file', 'list', '--ignore-working-copy', '-r', '@-', '--', fileset }, root, function(list)
            if list.code ~= 0 then return fail(list) end
            local function beforeUse(before)
                local handle = io.open(root .. '/' .. path, 'rb')
                if not handle then return jj.errorNotify('cannot read ' .. path) end
                local after = handle:read('*a')
                handle:close()
                if (before .. after):find('\0', 1, true) then return jj.errorNotify(path .. ' is binary') end
                local prepared = M.selectionApply(before, after, first, last)
                if not prepared then return jj.errorNotify('@ changed nothing on the selected lines') end

                jj.run({ 'op', 'log', '--ignore-working-copy', '--no-graph', '--limit', '1', '-T', 'id' }, root, function(op)
                    if op.code ~= 0 then return fail(op) end
                    changesConflicted(root, change, function(conflicted_before)
                        local prepared_file = vim.fn.tempname()
                        local out = assert(io.open(prepared_file, 'wb'))
                        out:write(prepared)
                        out:close()
                        jj.run({
                            'squash', '--from', '@', '--into', change, '--use-destination-message', '--tool', 'nvim-squash',
                            '--config', 'merge-tools.nvim-squash.program="cp"',
                            '--config', 'merge-tools.nvim-squash.edit-args=[' .. vim.json.encode(prepared_file) .. ', ' .. vim.json.encode('$right/' .. path) .. ']',
                            '--', fileset,
                        }, root, function(squash)
                            vim.fn.delete(prepared_file)
                            local function restore(reason)
                                jj.run({ 'op', 'restore', vim.trim(op.stdout) }, root, function(restored)
                                    vim.cmd('checktime')
                                    if restored.code ~= 0 then return jj.errorNotify(reason .. ', and restoring failed, see `jj op log`: ' .. restored.stderr) end
                                    jj.errorNotify(reason .. ', nothing was moved')
                                end)
                            end
                            if squash.code ~= 0 then return fail(squash) end
                            changesConflicted(root, change, function(conflicted_after)
                                local fresh = vim.tbl_filter(function(id) return not conflicted_before[id] end, vim.tbl_keys(conflicted_after))
                                if #fresh > 0 then
                                    table.sort(fresh)
                                    return restore('it would conflict in ' .. table.concat(fresh, ', '))
                                end
                                vim.cmd('checktime')
                                vim.notify(('jj: moved lines %d-%d of %s into %s'):format(first, last, path, change_short))
                            end)
                        end)
                    end)
                end)
            end
            -- a file that is new in @ has nothing before it
            if vim.trim(list.stdout) == '' then return beforeUse('') end
            jj.run({ 'file', 'show', '--ignore-working-copy', '-r', '@-', '--', fileset }, root, function(show)
                if show.code ~= 0 then return fail(show) end
                beforeUse(show.stdout)
            end, true)
        end)
    end)
end

local function targetPick(root, on_pick)
    jj.run({ 'log', '--no-graph', '-r', '::@- & mutable()', '-T', 'change_id.shortest(8) ++ "\\x1f" ++ description.first_line() ++ "\\n"' }, root, function(res)
        if res.code ~= 0 then return jj.errorNotify(res.stderr) end
        local items = vim.split(res.stdout, '\n', { trimempty = true })
        if #items == 0 then return jj.errorNotify('there is no mutable change below @') end
        vim.ui.select(items, {
            prompt = 'Squash into',
            format_item = function(item)
                local id, description = unpack(vim.split(item, '\31', { plain = true }))
                return id .. '  ' .. (description ~= '' and description or '(no description set)')
            end,
        }, function(item)
            if item then on_pick(vim.split(item, '\31', { plain = true })[1]) end
        end)
    end)
end

function M.squash(first, last, target)
    local buf = vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].buftype ~= '' or name == '' then return jj.errorNotify('not a file') end
    if vim.bo[buf].modified then return jj.errorNotify(vim.fn.fnamemodify(name, ':t') .. ' has unsaved changes') end
    local file = vim.uv.fs_realpath(name)
    if not file then return jj.errorNotify('not a file') end

    jj.run({ 'root', '--ignore-working-copy' }, vim.fs.dirname(file), function(res)
        if res.code ~= 0 then return jj.errorNotify(res.stderr) end
        local root = vim.uv.fs_realpath(vim.trim(res.stdout)) or vim.trim(res.stdout)
        local path = vim.fs.relpath(root, file)
        if not path then return jj.errorNotify('not inside ' .. root) end
        if target then return squashRun(root, path, first, last, target) end
        targetPick(root, function(picked) squashRun(root, path, first, last, picked) end)
    end)
end

return M
