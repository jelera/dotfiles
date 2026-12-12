#!/usr/bin/env bash
###############################################################################
#
# Dotfiles Installation Script
# Modern, modular dotfiles setup with mise version manager
#
# Usage: ./install.sh [options]
#
###############################################################################

set -e  # Exit on error

# Get the directory of this script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Source common functions
# shellcheck source=./install/common.sh
source "${SCRIPT_DIR}/install/common.sh"

# Source OS detection
# shellcheck source=./install/detect-os.sh
source "${SCRIPT_DIR}/install/detect-os.sh"

#----------------------------------------------------------------------------//
# => DEFAULT OPTIONS
#----------------------------------------------------------------------------//
INSTALL_HOMEBREW=true
INSTALL_PACKAGES=true
INSTALL_MISE=true
INSTALL_LANGUAGES=true
INSTALL_DOCKER=false   # opt-in: --with-docker
CREATE_SYMLINKS=true
SKIP_CONFIRMATION=false
DRY_RUN=false

#----------------------------------------------------------------------------//
# => PARSE ARGUMENTS
#----------------------------------------------------------------------------//
display_usage() {
    cat <<EOF
Dotfiles Installation Script

Usage: $0 [options]

Options:
  --minimal              Install only core tools (no languages)
  --no-homebrew          Skip Homebrew installation
  --no-packages          Skip package installation
  --no-mise              Skip mise installation
  --no-languages         Skip language runtime installation
  --no-symlinks          Skip symlinking dotfiles
  --with-docker          Also install Docker (opt-in; needed to run CI locally with act)
  --symlinks-only        Only create symlinks (skip everything else)
  --dry-run              Show what would be done without making changes
  -y, --yes              Skip confirmation prompts
  -h, --help             Show this help message

Examples:
  $0                     # Full installation
  $0 --minimal           # Core tools only
  $0 --symlinks-only     # Just link dotfiles
  $0 --no-languages -y   # Everything except languages, no prompts
  $0 --dry-run           # Preview what will be installed

Supported Platforms:
  - macOS (latest 2 versions)
  - Ubuntu 22.04 LTS
  - Ubuntu 24.04 LTS
  - Ubuntu 26.04 LTS
EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --minimal)
            INSTALL_LANGUAGES=false
            shift
            ;;
        --no-homebrew)
            INSTALL_HOMEBREW=false
            shift
            ;;
        --no-packages)
            INSTALL_PACKAGES=false
            shift
            ;;
        --no-mise)
            INSTALL_MISE=false
            INSTALL_LANGUAGES=false
            shift
            ;;
        --no-languages)
            INSTALL_LANGUAGES=false
            shift
            ;;
        --no-symlinks)
            CREATE_SYMLINKS=false
            shift
            ;;
        --with-docker)
            INSTALL_DOCKER=true
            shift
            ;;
        --symlinks-only)
            INSTALL_HOMEBREW=false
            INSTALL_PACKAGES=false
            INSTALL_MISE=false
            INSTALL_LANGUAGES=false
            INSTALL_DOCKER=false
            CREATE_SYMLINKS=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -y|--yes)
            SKIP_CONFIRMATION=true
            shift
            ;;
        -h|--help)
            display_usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            display_usage
            exit 1
            ;;
    esac
done

#----------------------------------------------------------------------------//
# => HELPER FUNCTIONS
#----------------------------------------------------------------------------//

# Setup local environment file from example
setup_local_env() {
    log_step "Setting up local environment file..."

    local env_local="${HOME}/.env.local"
    local env_example="${SCRIPT_DIR}/shell/.env.local.example"

    if is_dry_run; then
        if [[ ! -f "$env_local" ]]; then
            log_dry_run "Would create ${env_local} from ${env_example}"
        else
            log_dry_run "Would skip creating ${env_local} (already exists)"
        fi
        return 0
    fi

    # Only create if it doesn't exist
    if [[ ! -f "$env_local" ]]; then
        if [[ -f "$env_example" ]]; then
            cp "$env_example" "$env_local"
            log_success "Created ${env_local} from example"
            log_info "Edit ${env_local} to add your secrets and configuration"
        else
            log_warning "Example file not found: ${env_example}"
        fi
    else
        log_info "${env_local} already exists, skipping"
    fi
}

# Configure Git credential helper based on OS
configure_git_credentials() {
    log_step "Configuring Git credentials and credential helper..."

    local gitconfig_local="${HOME}/.gitconfig.local"

    if is_dry_run; then
        log_dry_run "Would configure Git credentials and credential helper in ${gitconfig_local}"
        return 0
    fi

    # Create or update .gitconfig.local
    if [[ ! -f "$gitconfig_local" ]]; then
        touch "$gitconfig_local"
        log_info "Created ${gitconfig_local}"
    fi

    # Fetch user info from GitHub CLI
    if fetch_git_user_from_gh; then
        # Set user name and email from GitHub
        # shellcheck disable=SC2154
        git config --file="$gitconfig_local" user.name "$GH_USER_NAME"
        # shellcheck disable=SC2154
        git config --file="$gitconfig_local" user.email "$GH_USER_EMAIL"
        log_success "Configured git user from GitHub: ${GH_USER_NAME} <${GH_USER_EMAIL}>"
    else
        log_info "Could not fetch user info from GitHub CLI"
        log_info "To enable automatic user info, ensure gh is authenticated:"
        log_info "  1. Run: gh auth refresh -h github.com -s user"
        log_info "  2. Re-run: ./install.sh --symlinks-only"
        log_info "Or manually set in ~/.gitconfig.local:"
        log_info "  git config --file ~/.gitconfig.local user.name 'Your Name'"
        log_info "  git config --file ~/.gitconfig.local user.email 'you@example.com'"
    fi

    # Remove any existing credential.helper settings from local config
    git config --file="$gitconfig_local" --unset-all credential.helper 2>/dev/null || true

    # shellcheck disable=SC2154
    if [[ "$OS" == "macos" ]]; then
        # macOS: Use built-in osxkeychain
        git config --file="$gitconfig_local" credential.helper osxkeychain
        log_success "Configured osxkeychain credential helper for macOS"
    elif [[ "$OS" == "ubuntu" ]]; then
        # Ubuntu/Kubuntu/Xubuntu: Use libsecret with Secret Service API
        # Works with GNOME Keyring, KWallet (ksecretd), and other Secret Service providers.
        # Ubuntu ships only the helper's source, so build it into ~/.local/bin (no sudo).
        local helper_path="${HOME}/.local/bin/git-credential-libsecret"
        local helper_src="/usr/share/doc/git/contrib/credential/libsecret/git-credential-libsecret.c"

        if [[ ! -x "$helper_path" ]] && command_exists git-credential-libsecret; then
            helper_path="$(command -v git-credential-libsecret)"
        fi

        if [[ ! -x "$helper_path" ]] && [[ -f "$helper_src" ]] && command_exists gcc && command_exists pkg-config \
            && pkg-config --exists libsecret-1 2>/dev/null; then
            log_info "Building git-credential-libsecret for ${OS_NAME}..."
            mkdir -p "$(dirname "$helper_path")"
            # shellcheck disable=SC2046
            gcc -O2 -o "$helper_path" "$helper_src" $(pkg-config --cflags --libs libsecret-1) \
                || log_warning "Failed to build libsecret helper"
        fi

        if [[ -x "$helper_path" ]]; then
            git config --file="$gitconfig_local" credential.helper "$helper_path"
            # shellcheck disable=SC2154
            case "${DESKTOP_ENV:-}" in
                KDE)
                    log_success "Configured libsecret credential helper for Kubuntu (KWallet)"
                    ;;
                XFCE)
                    log_success "Configured libsecret credential helper for Xubuntu (GNOME Keyring)"
                    ;;
                *)
                    log_success "Configured libsecret credential helper for Ubuntu"
                    ;;
            esac
        else
            log_warning "libsecret helper not available (needs gcc, pkg-config, libsecret-1-dev, git source in /usr/share/doc/git), using cache as fallback"
            git config --file="$gitconfig_local" credential.helper "cache --timeout=7200"
        fi
    else
        log_warning "Unknown OS, using cache credential helper"
        git config --file="$gitconfig_local" credential.helper "cache --timeout=7200"
    fi

    log_info "Git configuration written to ${gitconfig_local}"
}

# Make sure the SSH signing key is registered on GitHub (else commits show Unverified)
register_github_signing_key() {
    local pubkey="$1"
    local manual="gh auth refresh -h github.com -s admin:ssh_signing_key && gh ssh-key add ${pubkey} --type signing"
    local material registered

    if ! command_exists gh || ! gh auth status >/dev/null 2>&1; then
        log_warning "gh not authenticated: register the key as a Signing Key to get Verified commits:"
        log_info "  ${manual}"
        return 0
    fi

    material="$(cut -d' ' -f2 "$pubkey")"
    if registered="$(gh api user/ssh_signing_keys --jq '.[].key' 2>/dev/null)"; then
        if grep -qF "$material" <<< "$registered"; then
            log_info "Signing key already registered on GitHub"
            return 0
        fi
        if gh ssh-key add "$pubkey" --type signing --title "$(hostname) signing" >/dev/null 2>&1; then
            log_success "Registered signing key on GitHub"
            return 0
        fi
    fi

    log_warning "Could not register the signing key (needs the admin:ssh_signing_key scope). Run:"
    log_info "  ${manual}"
}

# Configure Git commit signing per machine (written to ~/.gitconfig.local)
# Preference: keep an existing choice > GPG secret key > passphrase-less SSH key.
# The tracked gitconfig only sets commit.gpgsign = true; the key lives here so
# the same dotfiles work on personal and work machines.
configure_git_signing() {
    log_step "Configuring Git commit signing..."

    local gitconfig_local="${HOME}/.gitconfig.local"

    if is_dry_run; then
        log_dry_run "Would configure Git commit signing in ${gitconfig_local}"
        return 0
    fi

    [[ -f "$gitconfig_local" ]] || touch "$gitconfig_local"

    if [[ -n "$(git config --file="$gitconfig_local" user.signingkey 2>/dev/null)" ]]; then
        log_info "Signing key already set in ${gitconfig_local}, skipping"
        return 0
    fi

    if command_exists gpg && gpg --list-secret-keys --with-colons 2>/dev/null | grep -q '^sec:'; then
        log_success "GPG secret key found, using GPG signing"
        return 0
    fi

    local ssh_key="" candidate
    for candidate in id_ed25519 id_ecdsa id_rsa; do
        if [[ -f "${HOME}/.ssh/${candidate}.pub" ]]; then
            ssh_key="${HOME}/.ssh/${candidate}.pub"
            break
        fi
    done

    if [[ -n "$ssh_key" ]]; then
        local signers="${HOME}/.ssh/allowed_signers"
        local email
        email="$(git config --file="$gitconfig_local" user.email 2>/dev/null || true)"
        git config --file="$gitconfig_local" gpg.format ssh
        git config --file="$gitconfig_local" user.signingkey "$ssh_key"
        if [[ -n "$email" ]]; then
            echo "${email} $(cut -d' ' -f1,2 "$ssh_key")" > "$signers"
            git config --file="$gitconfig_local" gpg.ssh.allowedSignersFile "$signers"
        fi
        log_success "No GPG key found, configured SSH signing with ${ssh_key}"
        register_github_signing_key "$ssh_key"
        return 0
    fi

    log_warning "No GPG or SSH key found: commits will fail to sign (commit.gpgsign = true)"
    log_info "Import a GPG key, or create ~/.ssh/id_ed25519 and re-run ./install.sh --symlinks-only"
}

# Bootstrap yq if needed (required for manifest parsing)
bootstrap_yq() {
    log_step "Checking for yq (required for manifest parsing)..."

    if command_exists yq; then
        log_info "yq already installed: $(yq --version 2>&1 | head -n1)"
        return 0
    fi

    if is_dry_run; then
        log_dry_run "Would bootstrap yq for manifest parsing"
        return 0
    fi

    log_info "yq not found, bootstrapping..."

    # Try mise first (if available)
    if command_exists mise; then
        log_info "Installing yq via mise..."
        if mise install yq@latest && mise reshim; then
            log_success "yq installed via mise"
            return 0
        else
            log_warning "Failed to install yq via mise, trying other methods..."
        fi
    fi

    # Try Homebrew (macOS or Linux with Homebrew)
    if command_exists brew; then
        log_info "Installing yq via Homebrew..."
        if brew install yq; then
            log_success "yq installed via Homebrew"
            return 0
        else
            log_warning "Failed to install yq via Homebrew, trying other methods..."
        fi
    fi

    log_error "Cannot bootstrap yq - neither mise nor Homebrew is available"
    log_error "Please install yq manually:"
    log_error "  - macOS/Linux: brew install yq (https://github.com/mikefarah/yq#macos--linux-via-homebrew)"
    log_error "  - Or download from: https://github.com/mikefarah/yq/releases"
    return 1
}

#----------------------------------------------------------------------------//
# => PRE-FLIGHT CHECKS
#----------------------------------------------------------------------------//
main() {
    require_non_root

    # Export DRY_RUN for use in subscripts
    export DRY_RUN

    if [[ "$DRY_RUN" == "true" ]]; then
        print_header "Dotfiles Installation (DRY RUN)"
        log_warning "DRY RUN MODE: No changes will be made"
        echo ""
    else
        print_header "Dotfiles Installation"
    fi

    # Detect OS
    detect_os || exit 1

    # Check prerequisites
    check_prerequisites || exit 1

    # Print installation plan
    print_installation_plan

    # Confirm installation
    if [[ "$SKIP_CONFIRMATION" != "true" && "$DRY_RUN" != "true" ]]; then
        echo ""
        if ! confirm "Proceed with installation?" "y"; then
            log_info "Installation cancelled"
            exit 0
        fi
    fi

    echo ""
    if [[ "$DRY_RUN" == "true" ]]; then
        log_step "Preview of installation steps (DRY RUN)..."
    else
        log_step "Starting installation..."
    fi

    #------------------------------------------------------------------------//
    # => INSTALLATION STEPS
    #------------------------------------------------------------------------//

    # Step 1: Install Homebrew
    if [[ "$INSTALL_HOMEBREW" == "true" ]]; then
        source "${SCRIPT_DIR}/install/homebrew.sh"
        install_homebrew || log_warning "Homebrew installation had issues (continuing)"

        # Step 1.5: Install Bash 4+ on macOS (required for optimized performance)
        install_bash_4_on_macos "$@" || log_warning "Bash 4+ installation had issues (continuing)"
    else
        log_info "Skipping Homebrew installation"
    fi

    # Step 1.6: Bootstrap yq (required for manifest parsing)
    if [[ "$INSTALL_PACKAGES" == "true" ]]; then
        bootstrap_yq || {
            log_error "Failed to bootstrap yq - cannot proceed with package installation"
            log_error "Please install yq manually and re-run the installer"
            exit 1
        }
    fi

    # Step 2: Install packages
    if [[ "$INSTALL_PACKAGES" == "true" ]]; then
        # Use manifest-based installation
        source "${SCRIPT_DIR}/install/packages-manifest.sh"

        # Determine profile based on flags
        local profile="dev"  # Default profile
        if [[ "$INSTALL_LANGUAGES" == "false" ]]; then
            profile="minimal"
        fi

        log_info "Installing packages with profile: $profile"

        # Use the default manifest directory (set in packages-manifest.sh)
        local manifest_dir
        # shellcheck disable=SC2153
        manifest_dir="${DEFAULT_MANIFEST_DIR:-${SCRIPT_DIR}/install/manifests}"

        # Convert DRY_RUN to dry_run argument format
        if [[ "$DRY_RUN" == "true" ]]; then
            install_from_manifest "$manifest_dir" "$profile" "true" || \
                log_warning "Some packages failed to install (continuing)"
        else
            install_from_manifest "$manifest_dir" "$profile" "false" || \
                log_warning "Some packages failed to install (continuing)"
        fi
    else
        log_info "Skipping package installation"
    fi

    # Step 2.5: Docker (opt-in via --with-docker)
    if [[ "$INSTALL_DOCKER" == "true" ]]; then
        # shellcheck source=./install/docker.sh
        source "${SCRIPT_DIR}/install/docker.sh"
        install_docker || log_warning "Docker installation had issues (continuing)"
    fi

    # Step 3: Install mise binary
    if [[ "$INSTALL_MISE" == "true" ]]; then
        source "${SCRIPT_DIR}/install/mise.sh"
        install_mise || log_warning "mise installation had issues (continuing)"
        configure_mise_shell_integration || log_warning "mise shell integration had issues (continuing)"
    else
        log_info "Skipping mise installation"
    fi

    # Step 4: Create symlinks (including mise config)
    if [[ "$CREATE_SYMLINKS" == "true" ]]; then
        source "${SCRIPT_DIR}/install/symlinks.sh"
        create_all_symlinks || log_warning "Some symlinks failed to create"
    else
        log_info "Skipping symlink creation"
    fi

    # Step 5: Setup mise config and install tools
    if [[ "$INSTALL_MISE" == "true" ]] && command_exists mise; then
        setup_mise_config || true
    fi

    # Step 6: Install language runtimes
    if [[ "$INSTALL_LANGUAGES" == "true" ]]; then
        if command_exists mise; then
            if confirm "Install language runtimes? (This takes 10-30 minutes)" "y"; then
                install_mise_tools || install_language_runtimes_fallback
            else
                log_info "Skipping language runtime installation"
            fi
        else
            log_warning "mise not available, skipping language installation"
        fi
    else
        log_info "Skipping language runtime installation"
    fi

    # Step 6: Setup local environment file
    setup_local_env

    # Step 7: Configure Git credential helper
    configure_git_credentials
    configure_git_signing

    # Step 8: Setup git hooks
    if command_exists lefthook; then
        log_step "Setting up git hooks with lefthook..."
        if [[ -f "${SCRIPT_DIR}/lefthook.yml" ]]; then
            cd "${SCRIPT_DIR}" && lefthook install
            log_success "Git hooks installed (shellcheck, gitleaks)"
        fi
    else
        log_info "Skipping git hooks (lefthook not installed)"
    fi

    #------------------------------------------------------------------------//
    # => POST-INSTALLATION
    #------------------------------------------------------------------------//

    print_header "Installation Complete!"

    # Show log file location if warnings/errors occurred
    if [[ -n "$LOG_FILE" && -f "$LOG_FILE" ]]; then
        # Only show warning if log file contains actual warnings or errors
        if grep -q '\[WARNING\]\|\[ERROR\]' "$LOG_FILE" 2>/dev/null; then
            echo ""
            log_warning "Some warnings or errors occurred during installation"
            log_info "Check the log file for details: $LOG_FILE"
            echo ""
        fi
    fi

    # Print next steps
    log_step "Next Steps"
    echo ""
    echo "1. Restart your shell or run:"
    echo "   source ~/.zshrc  (or ~/.bashrc)"
    echo ""
    echo "2. Configure your secrets in ~/.env.local:"
    echo "   nvim ~/.env.local"
    echo ""
    echo "3. Configure Powerlevel10k prompt (zsh only):"
    echo "   p10k configure"
    echo ""
    echo "4. Install Tmux plugins:"
    echo "   tmux source ~/.tmux.conf"
    echo "   Press: Ctrl-a + I  (capital I)"
    echo ""
    echo "5. Set zsh as your default shell (if not already):"
    echo "   chsh -s \$(which zsh)"
    echo ""
    echo "6. Git hooks are installed (shellcheck + gitleaks)"
    echo "   Run on demand: lefthook run pre-commit"
    echo ""

    if [[ "$INSTALL_LANGUAGES" == "true" ]] && command_exists mise; then
        echo "7. Verify installed tools:"
        echo "   mise list"
        echo "   ruby --version"
        echo "   node --version"
        echo "   python --version"
        echo ""
    fi

    log_info "Documentation:"
    echo "  README.md               - Overview and usage"
    echo "  docs/SECRETS.md         - Secrets management guide"
    echo "  docs/MISE.md            - mise usage guide (if exists)"
    echo "  MIGRATION_PLAN.md       - Migration details"
    echo ""

    log_success "Happy coding! 🚀"
}

# Run main function
main "$@"
