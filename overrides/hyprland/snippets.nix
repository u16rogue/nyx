{ lib, ... }: let
    mkOutput = monitor:
        if monitor.edid != null then
            "desc:" + lib.concatStringsSep " " (builtins.filter (part: part != null) [ monitor.edid.make monitor.edid.model monitor.edid.serial ])
        else
            monitor.id;
in {
    mkMonitor = monitor:
        if !monitor.enabled then
            ''hl.monitor({ output = ${builtins.toJSON (mkOutput monitor)}, disabled = true })''
        else let
            mode = if monitor.resolution == null then "highrr" else "${toString monitor.resolution.x}x${toString monitor.resolution.y}";
            refreshrate = lib.optionalString (monitor.refreshrate != null) "@${builtins.toJSON monitor.refreshrate}";
            position = if monitor.position == null then "auto" else "${toString monitor.position.x}x${toString monitor.position.y}";
        in ''hl.monitor({ output = ${builtins.toJSON (mkOutput monitor)}, mode = "${mode}${refreshrate}", position = "${position}", scale = ${toString monitor.scale} })'';
    # Brightness keys for the monitors that name a backlight. Picking the device matters: brightnessctl
    # would take the first one in the class, which can be a gpu driver's dummy (nvidia_0).
    mkBrightnessBinds = monitors: let
        devices = map (monitor: monitor.backlight) (builtins.filter (monitor: monitor.enabled && monitor.backlight != null) monitors);
        command = flags: step: lib.concatMapStringsSep '' .. " ; " .. '' (device:
            ''resolvePathCommand("brightnessctl") .. ${builtins.toJSON " -q ${flags}-d ${lib.escapeShellArg device} set ${step}"}''
        ) devices;
        # -n keeps the panel from going fully dark at the bottom of the range
        keys = { XF86MonBrightnessUp = command "" "5%+"; XF86MonBrightnessDown = command "-n " "5%-"; };
    in lib.optionals (devices != []) (lib.mapAttrsToList (key: cmd:
        ''hl.bind(${builtins.toJSON key}, hl.dsp.exec_cmd(${cmd}), { repeating = true, locked = true })''
    ) keys);
    mkWorkspaces = monitor: lib.mapAttrsToList (workspace: _:
        ''hl.workspace_rule({ workspace = ${builtins.toJSON workspace}, monitor = ${builtins.toJSON (mkOutput monitor)} })''
    ) monitor.workspaces;
}
