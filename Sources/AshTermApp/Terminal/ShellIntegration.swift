import Foundation

/// What the shell reports through ashTerm's integration hooks.
enum ShellEvent: Equatable {
    case commandStarted(String)
    case commandFinished(exitCode: Int?)
    case directoryChanged(String)
    /// First prompt, stamped by the shell's own clock.
    case ready(Date)

    /// Parses the payload of `ESC ] 6973 ; <payload> BEL`:
    /// `cmd;<base64 command>`, `done;<exit code>`, `cwd;<base64 path>`.
    init?(payload: String) {
        let parts = payload.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        guard let kind = parts.first else { return nil }
        let value = parts.count > 1 ? String(parts[1]) : ""
        func decoded() -> String? {
            Data(base64Encoded: value).map { String(decoding: $0, as: UTF8.self) }
        }
        switch kind {
        case "cmd": guard let command = decoded() else { return nil }; self = .commandStarted(command)
        case "done": self = .commandFinished(exitCode: Int(value))
        case "cwd": guard let path = decoded(), !path.isEmpty else { return nil }; self = .directoryChanged(path)
        case "ready": guard let seconds = Double(value) else { return nil }; self = .ready(Date(timeIntervalSince1970: seconds))
        default: return nil
        }
    }
}

/// Hooks that make zsh report commands to ashTerm, injected without touching the user's dotfiles.
///
/// The shell starts with `ZDOTDIR` pointing at our directory. Our `.zshenv` puts the user's
/// `ZDOTDIR` back, sources their `.zshenv`, and installs the hooks; zsh then reads the user's
/// `.zprofile` and `.zshrc` from their own `ZDOTDIR` as usual.
enum ShellIntegration {
    static let oscCode = 6973

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ashTerm/shell/zsh")
    }

    /// Writes the scripts; called at launch so they always match this version of the app.
    static func install() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try zshenv.write(to: directory.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
            try hooks.write(to: directory.appendingPathComponent("ashterm-integration.zsh"), atomically: true, encoding: .utf8)
        } catch {
            NSLog("ashTerm: cannot install shell integration: %@", String(describing: error))
        }
    }

    /// Environment changes for a new shell, or none if the shell is not supported.
    static func environment(shell: String, current: [String: String]) -> [String: String] {
        guard URL(fileURLWithPath: shell).lastPathComponent == "zsh",
              FileManager.default.fileExists(atPath: directory.appendingPathComponent(".zshenv").path)
        else { return [:] }
        var changes = [
            "ZDOTDIR": directory.path,
            "ASHTERM_INTEGRATION": directory.appendingPathComponent("ashterm-integration.zsh").path,
        ]
        if let original = current["ZDOTDIR"] { changes["ASHTERM_ZDOTDIR_ORIG"] = original }
        return changes
    }

    private static let zshenv = #"""
    # ashTerm shell integration. Restores your ZDOTDIR and loads your own .zshenv first.
    if [[ -n ${ASHTERM_ZDOTDIR_ORIG+x} ]]; then
      ZDOTDIR=$ASHTERM_ZDOTDIR_ORIG
      unset ASHTERM_ZDOTDIR_ORIG
    else
      unset ZDOTDIR
    fi
    typeset -g _ashterm_integration=${ASHTERM_INTEGRATION-}
    unset ASHTERM_INTEGRATION
    [[ -f ${ZDOTDIR:-$HOME}/.zshenv ]] && builtin source ${ZDOTDIR:-$HOME}/.zshenv
    [[ -n $_ashterm_integration && -o interactive && -r $_ashterm_integration ]] && builtin source $_ashterm_integration
    unset _ashterm_integration
    """#

    private static let hooks = #"""
    # ashTerm: report each command, its exit code and the working directory to the terminal.
    [[ -o interactive && -z $_ashterm_hooked ]] || return 0
    typeset -g _ashterm_hooked=1 _ashterm_running= _ashterm_pwd= _ashterm_ready=
    zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null

    _ashterm_b64() { builtin printf '%s' "$1" | /usr/bin/base64 | /usr/bin/tr -d '\n' }
    _ashterm_osc() { builtin printf '\e]6973;%s\a' "$1" }

    _ashterm_preexec() {
      _ashterm_osc "cmd;$(_ashterm_b64 "$1")"
      builtin printf '\e]133;C\a'
      _ashterm_running=1
    }

    _ashterm_precmd() {
      local code=$?
      if [[ -n $_ashterm_running ]]; then
        _ashterm_osc "done;$code"
        builtin printf '\e]133;D;%s\a' "$code"
        _ashterm_running=
      fi
      if [[ -z $_ashterm_ready ]]; then
        # Everything before this moment was the dotfiles loading, not the user's commands.
        _ashterm_ready=1
        _ashterm_osc "ready;${EPOCHREALTIME:-}"
      fi
      if [[ $PWD != "$_ashterm_pwd" ]]; then
        _ashterm_pwd=$PWD
        _ashterm_osc "cwd;$(_ashterm_b64 "$PWD")"
      fi
      # OSC 133 prompt mark: lets the terminal jump between commands.
      builtin printf '\e]133;A\a'
    }

    autoload -Uz add-zsh-hook
    # Added before your .zshrc runs, so these see the real exit code before other hooks.
    add-zsh-hook preexec _ashterm_preexec
    add-zsh-hook precmd _ashterm_precmd
    """#
}
