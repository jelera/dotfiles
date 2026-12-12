#!/usr/bin/env bash
# Symlink management for dotfiles
# Creates symlinks from home directory to dotfiles repository

# Get the directory of this script
# Use _INSTALL_SCRIPT_DIR to avoid overwriting parent's SCRIPT_DIR
_INSTALL_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Source common functions
# shellcheck source=install/common.sh
source "${_INSTALL_SCRIPT_DIR}/common.sh"

# Get dotfiles directory
DOTFILES_DIR="$(get_dotfiles_dir)"

# Backup directory with timestamp
BACKUP_DIR="${HOME}/.dotfiles.backup.$(date +%Y%m%d_%H%M%S)"

create_backup_dir() {
    if [[ ! -d "$BACKUP_DIR" ]]; then
        mkdir -p "$BACKUP_DIR"
        log_info "Created backup directory: $BACKUP_DIR"
    fi
}

backup_existing() {
    local target="$1"
    local name
    name="$(basename "$target")"

    if [[ -e "$target" || -L "$target" ]]; then
        create_backup_dir
        mv "$target" "${BACKUP_DIR}/${name}"
        log_info "Backed up: $name"
        return 0
    fi

    return 1
}

create_dotfile_symlink() {
    local source="$1"
    local target="$2"

    if [[ ! -e "$source" ]]; then
        log_error "Source file does not exist: $source"
        return 1
    fi

    if is_dry_run; then
        if [[ -e "$target" || -L "$target" ]]; then
            log_dry_run "Would backup and link: $(basename "$target") -> $source"
        else
            log_dry_run "Would link: $(basename "$target") -> $source"
        fi
        return 0
    fi

    # Backup if exists
    backup_existing "$target"

    # Create parent directory if needed
    local target_dir
    target_dir="$(dirname "$target")"
    if [[ ! -d "$target_dir" ]]; then
        mkdir -p "$target_dir"
    fi

    # Create symlink
    ln -sf "$source" "$target"
    log_success "Linked: $(basename "$target")"

    return 0
}

symlink_bash_configs() {
    log_step "Linking bash configuration..."

    if [[ -f "${DOTFILES_DIR}/bash/bashrc" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/bash/bashrc" "${HOME}/.bashrc"
    fi

    if [[ -f "${DOTFILES_DIR}/bash/bash_profile" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/bash/bash_profile" "${HOME}/.bash_profile"
    fi

    return 0
}

symlink_zsh_configs() {
    log_step "Linking zsh configuration..."

    if [[ -f "${DOTFILES_DIR}/zsh/zshrc" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/zsh/zshrc" "${HOME}/.zshrc"
    fi

    if [[ -f "${DOTFILES_DIR}/zsh/zshenv" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/zsh/zshenv" "${HOME}/.zshenv"
    fi

    return 0
}

# Add an Include for the shared SSH agent settings to ~/.ssh/config.
# Non-destructive: an existing ~/.ssh/config (e.g. on a work machine) is kept
# and only gets one Include line prepended (Include must precede Host blocks).
symlink_ssh_config() {
    log_step "Configuring SSH agent settings..."

    local snippet="${DOTFILES_DIR}/ssh/agent.conf"
    local ssh_dir="${HOME}/.ssh"
    local ssh_config="${ssh_dir}/config"
    local include_line="Include ${snippet}"

    if [[ ! -f "$snippet" ]]; then
        return 0
    fi

    if is_dry_run; then
        log_dry_run "Would add '${include_line}' to ${ssh_config}"
        return 0
    fi

    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir"

    if [[ -f "$ssh_config" ]] && grep -qxF "$include_line" "$ssh_config"; then
        log_info "SSH agent settings already included in ${ssh_config}"
        return 0
    fi

    local tmp
    tmp="$(mktemp "${ssh_dir}/config.XXXXXX")"
    {
        echo "# Shared SSH settings from dotfiles"
        echo "$include_line"
        echo
        if [[ -f "$ssh_config" ]]; then cat "$ssh_config"; fi
    } > "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$ssh_config"
    log_success "Added SSH agent settings Include to ${ssh_config}"

    return 0
}

symlink_git_configs() {
    log_step "Linking git configuration..."

    if [[ -f "${DOTFILES_DIR}/git/gitconfig" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/git/gitconfig" "${HOME}/.gitconfig"
    fi

    if [[ -f "${DOTFILES_DIR}/git/gitignore" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/git/gitignore" "${HOME}/.gitignore_global"
    fi

    if [[ -f "${DOTFILES_DIR}/git/gitmessage" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/git/gitmessage" "${HOME}/.gitmessage"
    fi

    return 0
}

symlink_gpg_config() {
    log_step "Linking GPG configuration..."

    if [[ -f "${DOTFILES_DIR}/gnupg/gpg-agent.conf" ]]; then
        # Ensure ~/.gnupg directory exists with correct permissions
        mkdir -p "${HOME}/.gnupg"
        chmod 700 "${HOME}/.gnupg"

        # Ensure bin/pinentry-auto exists and is executable
        if [[ -f "${DOTFILES_DIR}/bin/pinentry-auto" ]]; then
            chmod +x "${DOTFILES_DIR}/bin/pinentry-auto"
        else
            log_warning "pinentry-auto script not found - GPG signing may not work"
            return 1
        fi

        # Replace __DOTFILES_DIR__ placeholder with actual path
        local temp_conf="${HOME}/.gnupg/gpg-agent.conf.tmp"
        sed "s|__DOTFILES_DIR__|${DOTFILES_DIR}|g" \
            "${DOTFILES_DIR}/gnupg/gpg-agent.conf" > "$temp_conf"

        # Replace the target file
        mv "$temp_conf" "${HOME}/.gnupg/gpg-agent.conf"
        chmod 600 "${HOME}/.gnupg/gpg-agent.conf"

        log_success "GPG agent config created with pinentry-auto wrapper"
        log_info "Pinentry will auto-detect based on environment (GUI/terminal)"
        log_info "Restarting GPG agent..."
        gpgconf --kill gpg-agent 2>/dev/null || true
    fi

    return 0
}

symlink_tmux_config() {
    log_step "Linking tmux configuration..."

    if [[ -f "${DOTFILES_DIR}/tmux/tmux.conf" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/tmux/tmux.conf" "${HOME}/.tmux.conf"
    fi

    return 0
}

symlink_bin_scripts() {
    log_step "Linking utility scripts..."

    if [[ -d "${DOTFILES_DIR}/bin" ]]; then
        # Note: Most utilities are now shell functions in shell/functions
        # Keeping bin/ for compatibility or standalone scripts
        create_dotfile_symlink "${DOTFILES_DIR}/bin" "${HOME}/.bin"

        # Make scripts executable
        if [[ -d "${DOTFILES_DIR}/bin" ]]; then
            chmod +x "${DOTFILES_DIR}"/bin/* 2>/dev/null || true
            log_info "Made bin scripts executable"
        fi
    fi

    log_info "Tip: Add personal scripts to ~/bin.local (auto-loaded)"

    return 0
}

symlink_iterm2_config() {
    log_step "Configuring iTerm2..."

    if [[ "$OSTYPE" != "darwin"* ]]; then
        log_info "Skipping iTerm2 config (macOS only)"
        return 0
    fi

    if [[ ! -d "${DOTFILES_DIR}/iterm2" ]]; then
        log_warning "iTerm2 directory not found"
        return 1
    fi

    if is_dry_run; then
        log_dry_run "Would configure iTerm2 to load preferences from: ${DOTFILES_DIR}/iterm2"
        return 0
    fi

    # Configure iTerm2 to load preferences from dotfiles
    defaults write com.googlecode.iterm2 PrefsCustomFolder -string "${DOTFILES_DIR}/iterm2"
    defaults write com.googlecode.iterm2 LoadPrefsFromCustomFolder -bool true

    log_success "iTerm2 configured to load preferences from dotfiles"
    log_info "Restart iTerm2 for changes to take effect"

    return 0
}

symlink_vscode_config() {
    log_step "Configuring VS Code..."

    local user_dir
    case "$OSTYPE" in
        darwin*) user_dir="${HOME}/Library/Application Support/Code/User" ;;
        linux*) user_dir="${HOME}/.config/Code/User" ;;
        *)
            log_info "Skipping VS Code config (unsupported OS)"
            return 0
            ;;
    esac

    local file
    for file in settings.json keybindings.json; do
        create_dotfile_symlink "${DOTFILES_DIR}/vscode/${file}" "${user_dir}/${file}"
    done

    return 0
}

symlink_ripgrep_config() {
    log_step "Linking ripgrep configuration..."

    if [[ -f "${DOTFILES_DIR}/config/ripgrep/ripgreprc" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/config/ripgrep/ripgreprc" "${HOME}/.ripgreprc"
    fi

    return 0
}

symlink_config_dirs() {
    log_step "Linking XDG config directories..."

    # Ensure ~/.config exists
    mkdir -p "${HOME}/.config"

    # Link mise config file
    if [[ -f "${DOTFILES_DIR}/mise/config.toml" ]]; then
        mkdir -p "${HOME}/.config/mise"
        create_dotfile_symlink "${DOTFILES_DIR}/mise/config.toml" "${HOME}/.config/mise/config.toml"
    fi

    # Link Ghostty config if exists
    if [[ -d "${DOTFILES_DIR}/config/ghostty" ]]; then
        create_dotfile_symlink "${DOTFILES_DIR}/config/ghostty" "${HOME}/.config/ghostty"
    fi

    return 0
}

symlink_keyd_config() {
    log_step "Linking keyd configuration..."

    if [[ "$OSTYPE" != "linux-gnu"* ]]; then
        log_info "Skipping keyd config (Linux only)"
        return 0
    fi

    if [[ ! -f "${DOTFILES_DIR}/config/keyd/default.conf" ]]; then
        log_info "keyd config not found, skipping"
        return 0
    fi

    # Check if keyd is installed (supports both 'keyd' and 'keyd.rvaiya' from PPA)
    if ! command -v keyd &> /dev/null && ! command -v keyd.rvaiya &> /dev/null; then
        log_info "keyd not installed, skipping config link"

        # Provide version-specific installation instructions for Ubuntu
        if [[ "${OS:-}" == "ubuntu" ]] && [[ -n "${OS_VERSION:-}" ]]; then
            # Extract major version (e.g., "24" from "24.04")
            local ubuntu_major_version="${OS_VERSION%%.*}"

            # Ubuntu 25.04+ has keyd in official repos, older versions need PPA
            if [[ "$ubuntu_major_version" -ge 25 ]]; then
                log_info "Install with: sudo apt update && sudo apt install keyd"
            else
                log_info "Install with: sudo add-apt-repository ppa:keyd-team/ppa && sudo apt update && sudo apt install keyd"
            fi
        else
            # Fallback for non-Ubuntu or when OS_VERSION is not available
            log_info "Install keyd from your distribution's package manager or https://github.com/rvaiya/keyd"
        fi

        return 0
    fi

    if is_dry_run; then
        log_dry_run "Would link keyd config to /etc/keyd/default.conf (requires sudo)"
        return 0
    fi

    # keyd config requires sudo to link to /etc/keyd/
    log_info "Linking keyd config requires sudo..."

    if sudo -n true 2>/dev/null; then
        # Can sudo without password
        sudo mkdir -p /etc/keyd
        sudo ln -sf "${DOTFILES_DIR}/config/keyd/default.conf" /etc/keyd/default.conf
        log_success "Linked keyd config to /etc/keyd/default.conf"

        # Enable at boot and (re)start so the new config takes effect
        if sudo systemctl enable --now keyd 2>/dev/null; then
            sudo systemctl restart keyd
            log_success "Enabled and restarted keyd service"
        else
            log_info "Could not enable keyd service; run: sudo systemctl enable --now keyd"
        fi
    else
        # Need password for sudo
        log_info "Skipping keyd config link (requires sudo password)"
        log_info "To link manually, run:"
        log_info "  sudo mkdir -p /etc/keyd"
        log_info "  sudo ln -sf ${DOTFILES_DIR}/config/keyd/default.conf /etc/keyd/default.conf"
        log_info "  sudo systemctl restart keyd"
    fi

    return 0
}

create_all_symlinks() {
    log_step "Creating all dotfile symlinks..."

    symlink_bash_configs
    symlink_zsh_configs
    symlink_git_configs
    symlink_gpg_config
    symlink_ssh_config
    symlink_tmux_config
    symlink_ripgrep_config
    symlink_bin_scripts
    symlink_config_dirs
    symlink_iterm2_config
    symlink_vscode_config
    symlink_keyd_config

    log_success "All symlinks created"

    if [[ -d "$BACKUP_DIR" ]]; then
        echo ""
        log_info "Previous dotfiles backed up to:"
        log_info "  $BACKUP_DIR"
        echo ""
        log_info "To restore, run:"
        log_info "  cp -r ${BACKUP_DIR}/. ~/"
    fi

    return 0
}

remove_symlinks() {
    log_step "Removing dotfile symlinks..."

    local symlinks=(
        "${HOME}/.bashrc"
        "${HOME}/.bash_profile"
        "${HOME}/.zshrc"
        "${HOME}/.zshenv"
        "${HOME}/.gitconfig"
        "${HOME}/.gitignore_global"
        "${HOME}/.gitmessage"
        "${HOME}/.gnupg/gpg-agent.conf"
        "${HOME}/.tmux.conf"
        "${HOME}/.ripgreprc"
        "${HOME}/.bin"
        "${HOME}/.config/mise"
        "${HOME}/.config/ghostty"
        "${HOME}/Library/Application Support/Code/User/settings.json"
        "${HOME}/Library/Application Support/Code/User/keybindings.json"
        "${HOME}/.config/Code/User/settings.json"
        "${HOME}/.config/Code/User/keybindings.json"
    )

    # Also remove keyd config if it exists and points to our dotfiles
    if [[ -L "/etc/keyd/default.conf" ]] && sudo -n true 2>/dev/null; then
        if readlink "/etc/keyd/default.conf" | grep -q "$DOTFILES_DIR"; then
            sudo rm "/etc/keyd/default.conf"
            log_info "Removed symlink: /etc/keyd/default.conf"
        fi
    fi

    for symlink in "${symlinks[@]}"; do
        if [[ -L "$symlink" ]]; then
            # Check if it points to our dotfiles
            if readlink "$symlink" | grep -q "$DOTFILES_DIR"; then
                rm "$symlink"
                log_info "Removed symlink: $(basename "$symlink")"
            fi
        fi
    done

    log_success "Symlinks removed"
    return 0
}

restore_from_backup() {
    local backup_dir="$1"

    if [[ ! -d "$backup_dir" ]]; then
        log_error "Backup directory does not exist: $backup_dir"
        return 1
    fi

    log_step "Restoring from backup: $backup_dir"

    # First remove existing symlinks
    remove_symlinks

    # Copy files back
    cp -R "${backup_dir}"/. "${HOME}/"

    log_success "Restored from backup"
    return 0
}

verify_symlinks() {
    log_step "Verifying symlinks..."

    local symlinks=(
        "${HOME}/.bashrc"
        "${HOME}/.zshrc"
        "${HOME}/.gitconfig"
        "${HOME}/.gnupg/gpg-agent.conf"
        "${HOME}/.tmux.conf"
        "${HOME}/.ripgreprc"
        "${HOME}/.bin"
        "${HOME}/.config/ghostty"
    )

    local all_valid=true

    for symlink in "${symlinks[@]}"; do
        if [[ -L "$symlink" ]]; then
            local target
            target="$(readlink "$symlink")"

            if [[ -e "$target" ]]; then
                log_success "✓ $(basename "$symlink") -> $target"
            else
                log_error "✗ $(basename "$symlink") -> $target (broken link)"
                all_valid=false
            fi
        else
            log_warning "  $(basename "$symlink") (not a symlink)"
        fi
    done

    # Check keyd config if on Linux
    if [[ "$OSTYPE" == "linux-gnu"* ]] && [[ -L "/etc/keyd/default.conf" ]]; then
        local target
        target="$(readlink /etc/keyd/default.conf)"
        if [[ -e "$target" ]]; then
            log_success "✓ /etc/keyd/default.conf -> $target"
        else
            log_error "✗ /etc/keyd/default.conf -> $target (broken link)"
            all_valid=false
        fi
    fi

    if $all_valid; then
        log_success "All symlinks are valid"
        return 0
    else
        log_warning "Some symlinks are broken or missing"
        return 1
    fi
}

# Main execution if not sourced
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    print_header "Dotfiles Symlink Management"

    case "${1:-}" in
        create|install)
            create_all_symlinks
            verify_symlinks
            ;;
        remove|uninstall)
            remove_symlinks
            ;;
        restore)
            if [[ -z "${2:-}" ]]; then
                log_error "Usage: $0 restore <backup_directory>"
                exit 1
            fi
            restore_from_backup "$2"
            ;;
        verify)
            verify_symlinks
            ;;
        *)
            echo "Usage: $0 {create|remove|restore|verify}"
            echo ""
            echo "Commands:"
            echo "  create   - Create all dotfile symlinks"
            echo "  remove   - Remove all dotfile symlinks"
            echo "  restore  - Restore from backup directory"
            echo "  verify   - Verify symlinks are valid"
            exit 1
            ;;
    esac
fi
