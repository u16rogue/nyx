-- blink's snippet source wants a directory with a file (or a directory of files) per filetype and
-- reads the top level keys of a file as snippet names. ours are single files keyed by filetype with
-- comments allowed (see ../snippets.json for the shape), so every filetype of every file is written
-- out as <dir>/<filetype>/<source>.json into a temporary directory for blink to scan. the files:
--   common:  snippets.json of this config, on the runtimepath (package.nix)
--   project: the nearest snippets.json at or above the startup directory
-- both are read once at startup. a prefix that is in both is offered twice, nothing overrides
local M = {}

-- writes the filetypes of <file> into <dir>, <source> names the files so the sources don't collide
local function fileSplit(file, source, dir)
    local handle = io.open(file, 'r')
    if not handle then return end
    local text = handle:read('*a')
    handle:close()

    local ok, by_filetype = pcall(vim.json.decode, text, { skip_comments = true })
    if not ok or type(by_filetype) ~= 'table' or vim.islist(by_filetype) and next(by_filetype) ~= nil then
        vim.notify(('snippets: %s is not an object of filetypes%s'):format(file, ok and '' or ': ' .. by_filetype),
            vim.log.levels.WARN)
        return
    end

    for filetype, snippets in pairs(by_filetype) do
        -- the filetype becomes a directory name. anything that isn't a table of snippets is skipped,
        -- which is all of a snippets.json that happens to be something else
        if type(snippets) == 'table' and next(snippets) ~= nil and not filetype:find('^%.') and not filetype:find('/') then
            local filetype_dir = vim.fs.joinpath(dir, filetype)
            vim.fn.mkdir(filetype_dir, 'p')
            local out = assert(io.open(vim.fs.joinpath(filetype_dir, source .. '.json'), 'w'))
            out:write(vim.json.encode(snippets))
            out:close()
        end
    end
end

-- the directory for the `search_paths` of blink's snippet source
function M.dirBuild()
    -- inside neovim's own temporary directory, removed when it exits
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')

    local common = vim.api.nvim_get_runtime_file('snippets.json', false)[1]
    if common then fileSplit(common, 'common', dir) end
    local project = vim.fs.find('snippets.json', { upward = true, type = 'file', path = vim.fn.getcwd() })[1]
    if project then fileSplit(project, 'project', dir) end

    return dir
end

return M
