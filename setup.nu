# setup.nu
#
# One-time setup for this Nushell config. config.nu runs this automatically
# on the first startup, when generated/init.nu doesn't exist yet, and again
# after a Nushell upgrade (the version is recorded in generated/nu-version.txt),
# so bundled plugins are re-registered at their new paths.
#
# It appends startup scripts and generated completions into generated/init.nu
# when the programs are installed. autoload/_load-generated.nu sources that
# file on later startups.
#
# It also caches brew's prefix in generated/homebrew-prefix.txt, which
# modules/homebrew.nu reads instead of spawning `brew --prefix` on every startup.
#
# It also installs the local Git hooks: core.hooksPath points at this
# repository's own .git/hooks, and a post-merge hook re-runs setup.nu after a
# pull brings in new commits. That hook passes --prompt, so the pull asks before
# anything is regenerated. Hooks from any hooksPath that was in effect before
# are linked in, so hooks configured globally keep working.
#
# Re-run it manually to refresh the generated script, after upgrading Homebrew,
# or after adding a Git hook:
#   nu ($nu.default-config-dir | path join setup.nu)
#
# mise is handled separately in config.nu, regenerated fresh every shell
# start instead of cached here.

const generated_file = ($nu.default-config-dir | path join "generated" "init.nu")

# Written at the end of setup so config.nu can detect a Nushell upgrade: the
# bundled plugins move to a new versioned path, and their registry entries must
# be refreshed (see add-plugin).
const nu_version_file = ($nu.default-config-dir | path join "generated" "nu-version.txt")

# Run `program ...args` and append stdout to generated/init.nu.
# Skips the program when it is not installed.
def generate [program: string, ...args: string] {
    if not (installed $program) {
        print $"($program) is not installed; skipped"
        return
    }

    $"\n# --- ($program) ---\n" | save --append $generated_file
    run-external $program ...$args | save --append $generated_file
    print $"Appended ($program)"
}

def installed [name: string] {
    not (which $name | where type == external | is-empty)
}

const homebrew_prefix_file = ($nu.default-config-dir | path join "generated" "homebrew-prefix.txt")

# Cache `brew --prefix`, which is stable for a given install and slow to
# shell out to on every startup.
def generate-homebrew-prefix [] {
    if not (installed brew) {
        print "brew is not installed; skipped"
        return
    }

    mkdir ($homebrew_prefix_file | path dirname)
    ^brew --prefix | str trim | save -f $homebrew_prefix_file
    print $"Wrote ($homebrew_prefix_file)"
}

# Append `generate completions` output for one command to generated/init.nu.
# A plain statement, not a call inside `each`: a bare call in a closure's `if`
# implicitly inherits the closure's piped input, which `generate completions`
# then mistakes for --help/man text piped to it.
def generate-completion [command: string] {
    if not (installed $command) {
        print $"($command) is not installed; skipped"
        return
    }

    $"\n# --- completions: ($command) ---\n" | save --append $generated_file
    generate completions $command | save --append $generated_file
    print $"Appended completions for ($command)"
}

# Register a nu plugin. Checks next to the `nu` binary first (eg. "gstat"),
# then falls back to `mise which` (eg. a cargo-backend mise tool). Re-registers
# when the recorded path no longer matches: Homebrew upgrades move the keg to a
# new versioned Cellar directory, leaving the old registry entry pointing at a
# binary that no longer exists (which silently breaks eg. the prompt's gstat).
def add-plugin [name: string] {
    let bundled_path = ($nu.current-exe | path dirname | path join $"nu_plugin_($name)")

    let plugin_path = if ($bundled_path | path exists) {
        $bundled_path
    } else if (installed mise) {
        let result = (^mise which $"nu_plugin_($name)" | complete)
        if $result.exit_code == 0 { $result.stdout | str trim } else { null }
    } else {
        null
    }

    if $plugin_path == null or ($plugin_path | is-empty) or not ($plugin_path | path exists) {
        print $"nu_plugin_($name) is not installed; skipped"
        return
    }

    # `plugin add` stores the canonical path (symlinks resolved), so compare
    # against that rather than the PATH symlink we may have been handed.
    let canonical_path = (do -i { ^realpath $plugin_path | str trim } | default $plugin_path)
    let registered = (plugin list | where name == $name)

    if ($registered | is-empty) {
        plugin add $plugin_path
        print $"Registered ($name)"
    } else if ($registered.0.filename? | default "") != $canonical_path {
        plugin add $plugin_path
        print $"Re-registered ($name): ($registered.0.filename?) -> ($canonical_path)"
    } else {
        print $"($name) already registered"
    }
}

# Plugins are compiled against a specific Nushell plugin protocol, so one built
# for another Nu version fails at the handshake. `plugin add` performs that
# handshake, so probe each registered plugin against a throwaway registry and
# warn about the ones that can't be used. This matters for third-party plugins
# (eg. mise-installed ones), which setup can't upgrade by itself; bundled
# plugins are already corrected by add-plugin above.
def check-plugins [] {
    let scratch = ($nu.temp-dir | path join $"nu-plugin-check-($nu.pid).msgpackz")
    ^rm -f $scratch

    let nu_version = (version | get version)
    # Fresh process: plugin list here is cached from startup, so entries that
    # add-plugin just re-registered would still show their old paths.
    let plugins = (^nu -c 'plugin list | select name version filename | to json' | from json)
    for plugin in $plugins {
        let failure = (try {
            plugin add $plugin.filename --plugin-config $scratch
            null
        } catch {|err|
            ($err.msg | lines | first)
        })

        if $failure != null {
            print $"WARNING: plugin ($plugin.name) ($plugin.version) does not work with Nushell ($nu_version)"
            print $"  ($failure)"
            print $"  reinstall it for Nushell ($nu_version), or remove it with: plugin rm ($plugin.name)"
        }
    }

    ^rm -f $scratch
}

# --- Git hooks -------------------------------------------------------------

# Local post-merge hook, written by setup.nu because .git/hooks is not tracked.
# It is a Nushell script run through its shebang, so the hook is one line: a
# pull that brings in new commits asks before re-running setup.nu (--prompt),
# which then regenerates generated/init.nu, the Homebrew prefix, and the
# plugins.
const post_merge_hook = '#!/usr/bin/env nu
# Managed by setup.nu: ask whether to regenerate the generated files after a
# pull brings in new commits. Edit setup.nu rather than this file; it is
# rewritten when they differ.
exec nu (git rev-parse --show-toplevel | path join setup.nu) --prompt
'

# Ask before doing anything, for the post-merge hook so a pull does not run
# setup.nu unasked. `input` reads the controlling terminal rather than stdin,
# so this works from a Git hook (Git gives hooks /dev/null on stdin) and fails
# fast when there is no terminal at all, such as a GUI Git client.
def confirm-run [] {
    let answer = (try { input "Run setup.nu now? [y/N] " } catch { null })
    if $answer == null {
        print "setup.nu: no terminal to prompt on; skipped (run it manually)"
        return false
    }
    if (($answer | str trim | str lowercase) in ["y" "yes"]) {
        return true
    }
    print "setup.nu: skipped"
    false
}

# Run git in this directory and return its trimmed stdout, or null when the
# command fails (for example when this directory is not a Git checkout).
# Arguments are a list so Git flags don't look like Nushell flags.
def git-output [args: list<string>] {
    let result = (^git -C $nu.default-config-dir ...$args | complete)
    if $result.exit_code == 0 { $result.stdout | str trim } else { null }
}

# Resolve a possibly relative directory from Git config. Git resolves
# core.hooksPath relative to the top of the working tree.
def resolve-dir [repo: string, dir: string] {
    if ($dir | str starts-with "/") {
        $dir | path expand
    } else {
        $repo | path join $dir | path expand
    }
}

# Install this repository's local Git hooks, leaving any shared hooks directory
# untouched:
#
# * point core.hooksPath at the repository's own hooks directory (locally),
# * link in the hooks from the directory that was in effect before, so global
#   hooks such as commit-msg keep running,
# * write post-merge so a pull re-runs setup.nu.
#
# Idempotent: already correct files and symlinks are left alone.
def install-git-hooks [] {
    if not (installed git) {
        print "git is not installed; skipped"
        return
    }

    let repo = (git-output [rev-parse --show-toplevel])
    if $repo == null {
        print "Not a git repository; skipped"
        return
    }

    let common_dir = (git-output [rev-parse --git-common-dir])
    let hooks_dir = (resolve-dir $repo $common_dir | path join "hooks")

    # Captured before the override, so a re-run still knows which directory to
    # inherit from (normally the shared global one).
    let inherited = ([
            (git-output [config --get core.hooksPath])
            (git-output [config --global --get core.hooksPath])
        ]
        | compact
        | each {|dir| resolve-dir $repo $dir }
        | uniq
        | where {|dir| $dir != $hooks_dir })

    mkdir $hooks_dir

    let hook_file = ($hooks_dir | path join "post-merge")
    let current = (if ($hook_file | path exists) { open --raw $hook_file } else { "" })
    if $current != $post_merge_hook {
        $post_merge_hook | save -f $hook_file
        print $"Wrote ($hook_file)"
    }
    ^chmod +x $hook_file

    if (git-output [config --local --get core.hooksPath]) != $hooks_dir {
        ^git -C $repo config --local core.hooksPath $hooks_dir
        print $"Set core.hooksPath to ($hooks_dir)"
    }

    for dir in $inherited {
        if not ($dir | path exists) { continue }
        for hook in (ls $dir | where type in [file symlink]) {
            let name = ($hook.name | path basename)
            let target = ($hooks_dir | path join $name)
            if ($name | str ends-with ".sample") or ($target | path exists) { continue }
            ^ln -s $hook.name $target
            print $"Linked ($name) from ($dir)"
        }
    }
}

def main [
    --prompt (-p) # ask before running; used by the post-merge Git hook
] {
    if $prompt and not (confirm-run) {
        return
    }

    mkdir ($generated_file | path dirname)
    "# Generated by setup.nu. Do not edit.\n" | save -f $generated_file

    generate atuin init nu -- --disable-up-arrow
    generate carapace _carapace nushell
    generate zoxide init nushell
    generate-homebrew-prefix
    generate-completion mole
    generate-completion colima
    generate-completion opencode
    add-plugin formats
    add-plugin gstat
    add-plugin skim
    check-plugins
    install-git-hooks

    version | get version | save -f $nu_version_file
    print $"Wrote ($nu_version_file)"
}
