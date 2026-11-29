-- `:jj <subcommand>`: jujutsu from inside the editor. A subcommand is a module of its own
-- (`show.lua`, `squash.lua`, `who.lua`), this is the command they hang off and what they share.

local M = {}

function M.errorNotify(msg)
    vim.notify('jj: ' .. vim.trim(msg), vim.log.levels.ERROR)
end

-- `raw` keeps the output byte for byte, text mode turns \r\n into \n
function M.run(args, cwd, on_done, raw)
    local cmd = vim.list_extend({ 'jj', '--no-pager', '--color=never' }, args)
    local ok, err = pcall(vim.system, cmd, { cwd = cwd, text = not raw }, function(res)
        vim.schedule(function() on_done(res) end)
    end)
    if not ok then on_done({ code = 1, stdout = '', stderr = tostring(err) }) end
end

function M.command(opts)
    local args = vim.list_slice(opts.fargs, 2)
    if opts.fargs[1] == 'show' then
        require('jj.show').show(args)
    elseif opts.fargs[1] == 'squash' and #args <= 1 then
        -- no count is no selection, the line the cursor happens to be on is not one
        if opts.range == 0 then return M.errorNotify('squash needs a range, select the lines first') end
        require('jj.squash').squash(opts.line1, opts.line2, args[1])
    elseif opts.fargs[1] == 'who' and #args == 0 then
        require('jj.who').toggle()
    else
        M.errorNotify("usage: jj show [revsets...]  |  '<,'>jj squash [change]  |  jj who")
    end
end

function M.complete(lead, line, pos)
    local words = vim.split(line:sub(1, pos):gsub("^[^%a]*", ''), '%s+', { trimempty = true })
    if lead ~= '' then table.remove(words) end
    local candidates = { 'show', 'squash', 'who' }
    if #words > 1 then
        candidates = { '@', '@-' }
        local changes = vim.system({ 'jj', '--no-pager', '--color=never', 'log', '--ignore-working-copy', '--no-graph', '-r', '::@- & mutable()', '-T', 'change_id.shortest(8) ++ "\\n"' }, { text = true }):wait(1000)
        if changes.code == 0 then vim.list_extend(candidates, vim.split(changes.stdout, '\n', { trimempty = true })) end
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
