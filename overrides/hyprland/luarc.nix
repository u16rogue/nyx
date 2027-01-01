{ writeText, hyprland, ... }: writeText "hyprland-luarc.json" (builtins.toJSON {
    runtime.version = "Lua 5.5";
    workspace = { checkThirdParty = false; library = [ "${hyprland}/share/hypr/stubs" ]; };
})
