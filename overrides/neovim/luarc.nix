{ writeText, neovim-unwrapped, plugins, ... }: writeText "neovim-luarc.json" (builtins.toJSON {
    runtime = {
        version = "LuaJIT";
        path = [ "?.lua" "?/init.lua" "lua/?.lua" "lua/?/init.lua" ]; # require() also searches lua/, like neovim's runtimepath does
    };
    workspace = {
        checkThirdParty = false;
        useGitIgnore = false;
        library = [ "${neovim-unwrapped}/share/nvim/runtime/lua" "\${3rd}/luv/library" ] ++ map (p: "${p.plugin or p}/lua") plugins;
    };
})
