# This file is used to override default Nushell settings, define
# (or import) custom commands, or run any other startup tasks.
# See https://www.nushell.sh/book/configuration.html
#
# Nushell sets "sensible defaults" for most configuration settings, 
# so your `config.nu` only needs to override these defaults if desired.
#
# You can open this file in your default editor using:
#     config nu
#
# You can also pretty-print and page through the documentation for configuration
# options using:
#     config nu --doc | nu-highlight | less -R

# Run setup.nu on first use, so the rest of this file can assume the
# generated/ files it produces already exist. Also re-run it after a Nushell
# upgrade: Homebrew moves the bundled plugins to a new versioned path, and
# setup.nu re-registers them there (and warns about any that can't be used).
let generated_init_file = ($nu.default-config-dir | path join "generated" "init.nu")
let nu_version_file = ($nu.default-config-dir | path join "generated" "nu-version.txt")
let setup_needed = (
    (not ($generated_init_file | path exists))
    or (not ($nu_version_file | path exists))
    or ((open --raw $nu_version_file | str trim) != (version | get version))
)
if $setup_needed {
    ^nu ($nu.default-config-dir | path join "setup.nu")
}

use modules/base.nu *

# Set zoxide data directory
$env._ZO_DATA_DIR = xdg data-dir "zoxide"

use modules/clip.nu
use modules/docker.nu *
use modules/epoch.nu
# use modules/gabbr.nu *
use modules/git.nu *
use modules/homebrew.nu
use modules/models.nu
use modules/port.nu *
use modules/quota.nu *
use modules/search.nu *

# gabbr add J '| from json -o'
# gabbr add HI '| nu-highlight'

# abbreviations
$env.config = {
    abbreviations: {
        g: "git"
        gp: "git pull"
        gs: "git status"
        k: "kubectl"
        la: "ls -la"
        ll: "ls -l"
        m: "mise"
        mr: "mise run"
    }
    completions: {
        # algorithm: "fuzzy"
        persistent_menus: true
    }
    display_errors: {exit_code: true}
    rm: {always_trash: true}
    show_banner: false
    use_kitty_protocol: true
}

use std/util "path add"

# Update PATH
path add ($nu.home-dir | path join "bin") $env.XDG_BIN_HOME ($nu.home-dir | path join "share" "bin")
path add "/usr/local/bin/" "/usr/local/sbin/"

# Dedup PATH and drop dirs that no longer exist, before baking it below.
$env.PATH = ($env.PATH | uniq | where {|p| $p | path exists })

# Carapace as the fallback completer for external commands.
def carapace_completer [place: record] {
    carapace $place.command.0 nushell ...$place.command | from json
}

$env.config.completions.external = {
    enable: true
    max_results: 100
    completer: {|place| carapace_completer $place }
}

# nu has no live `eval`, so mise's init bakes a PATH snapshot. Regenerate it
# last, here; autoload/_load-generated.nu sources it after this file fully runs.
if not (which mise | where type == external | is-empty) {
    let mise_init_file = $nu.default-config-dir | path join "generated" "mise.nu"
    mkdir ($mise_init_file | path dirname)
    ^mise activate nu | save -f $mise_init_file
}
