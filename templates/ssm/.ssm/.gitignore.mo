**
.*
!/.gitignore
!/flake.nix
!/flake.lock
!/AGENTS.md
!/.jj.toml

!/clanker-ref/
!/clanker-ref/**/
!/clanker-ref/**/*.md

!/.nyx-sbx/
!/.nyx-sbx/dev-hook.sh
!/.nyx-sbx/share/

!/secretspec.toml
!/secrets/

!/scripts/

!/.ignore
!/.nvim.lua
!/snippets.json

{{#subprojects}}
!/{{.}}/
{{/subprojects}}
