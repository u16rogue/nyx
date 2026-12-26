# Workspace terminal boundary (open design thread)

The user wants this raised again whenever work touches the sandbox's terminal, images, notifications, Zellij, tmux or a Rex or WezTerm move. It is undecided. Read it before proposing anything in that area.

## The shape

`[session manager] -> [session [sandbox -> [multiplexer]]]`. Today: host tmux (one pane per context), `sbx-shell` sandbox, the dev hook's Zellij inside with the `zellij.kdl` layout (editor, shell, agent). Every ssm project ships that layout. Zellij is inside because the sandbox has a single entry shell, not for security.

## Wants

- Terminal images inside the sandbox (yazi previews, a planned Neovim markdown renderer that draws graphics).
- Rich notifications, with details and actions. Today they go over the filtered session bus, see [scripts/sbx-shell.md](scripts/sbx-shell.md#session-bus).
- Nothing the sandbox writes may become a sandbox escape. The user rates this above the features.

## Settled

- No `allow-passthrough`, no raw sandbox escapes to Ghostty. A hardened Ghostty doesn't change that. Hardening is a blocklist, Ghostty's replies to queries come back through tmux as keystrokes, possibly into another pane, and kitty's file media (`t=f`, `t=t`, `t=s`) can't be turned off.
- tmux is not to be the security boundary. The sandbox is also started straight from Ghostty, where today nothing filters at all (images work there for that reason).
- Clipboard writes from the sandbox stay on, the user yanks code. Ghostty's paste protection covers newline and bracketed paste breakout pastes.
- Ghostty hardening was proposed as a baseline: notifications, progress and OSC 8 off, pin the default-off reports. `osc-color-report-format` stays at its default (replies are fixed hex, Neovim and Zellij need them). Not applied yet.

## The core point

Code inside the sandbox is attacker controlled once compromised, so Zellij or any server there filters nothing. The boundary has to be host code reading hostile input. Prefer one that re-renders from parsed state (what tmux, Zellij and a terminal do) over one that filters a byte stream. A filter has to split sequences exactly as the next parser does, a re-renderer only ever emits its own output. Keep that input as narrow as possible.

## Options

- Terminal emulator inside the sandbox (the Qubes model, also what the nixpak GUI overrides already do): Ghostty runs in the sandbox and only Wayland surfaces cross. Escapes are then parsed by sandboxed code, so images, OSC 52 and the rest work without any filter, and a compromised terminal is still inside. The session manager becomes the compositor (one Ghostty window per context) instead of tmux, and attaching over ssh is lost. To verify before trusting it: a raw Wayland socket on Hyprland gives a client screencopy, virtual keyboard and clipboard data-control, so it needs `wp_security_context_v1` (what Flatpak uses, `way-secure` for plain bwrap) or Hyprland's permission system, not checked which of these Hyprland enforces. Also GPU access (`/dev/dri`) is new kernel attack surface (software rendering avoids it), Wayland clipboard reads replace the OSC 52 prompt, and Ghostty must not join the host instance over D-Bus. Raised 2026-12, not discussed with the user beyond the first mention.
- The wayland half of that exists: GUI applications run inside the sandbox through a filtered wayland socket, per context opt-in. See [scripts/sbx-shell.md](scripts/sbx-shell.md) under Context config.
- Rex (Superlogical, libghostty based): server per sandbox, one client as session manager. The client gets screen state over Rex's protocol, not raw bytes, so it is the right shape. Blockers checked 2026-12: no Linux client yet (macOS and iOS, Windows alpha, Linux server only), the docs don't mention images at all, and Rex assumes servers are trusted. A server can queue client actions (`rex.client.queue`, `client.action`) and show prompts on every connected app. To find out: Linux client timing, kitty graphics from server to client, what a hostile server can make a client do, whether one server can reach another through a shared client, whether the client is open source. Docs are at `https://www.superlogical.com/rex/docs/llms-full.txt`.
- WezTerm multiplexer: `wezterm-mux-server` per sandbox on a Unix socket, the WezTerm GUI as the client. It is the same shape as Rex and exists on Linux now. Not verified: whether images and toast notifications cross the multiplexer connection, what the client does on a hostile server's say (clipboard, alerts, user vars feeding the client's Lua), and how active maintenance is.
- Host Zellij instead of host tmux: it re-renders and has kitty graphics (0.45+). Its file and temp file media let a sandbox make it open host paths, check whether they can be turned off. No Unicode placeholders in 0.46.1 ([zellij#5878](https://github.com/zellij-org/zellij/pull/5878)).
- A host-side relay in `sbx-shell`: a new pty for the sandbox and a host process between it and the outer terminal. It also closes the raw outer tty access (`/proc/1/fd/1`). Better as a single-pane re-renderer on libghostty-vt than as a byte filter, see the core point. It re-emits images from its own state (data only, size capped, replies suppressed) and can do Unicode placeholders. Under tmux it would still need passthrough on that pane, used only by the relay, and the images ghost on redraw without placeholders.
- Text-mode graphics (chafa symbols, half blocks with truecolor): works everywhere today at low fidelity.

## Neovim renderer, whatever wins

Kitty protocol, direct transmission (`t=d`), direct placement, query before drawing, fall back to text mode when nothing answers. Keep the emitter swappable so Unicode placeholders can replace placement once the chain supports them.
