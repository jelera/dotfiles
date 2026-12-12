#!/usr/bin/env bash
# Opt-in Docker installation (./install.sh --with-docker)
#
# Not part of the default install: Docker needs sudo, a system daemon and, on
# Linux, membership in the `docker` group (which is root-equivalent). Used for
# running CI locally with `act` (see "Running CI Locally" in AGENTS.md).
#
# Requires: install/common.sh (log_*, command_exists, is_dry_run, confirm) and
# OS detection ($OS) to be sourced first.

# Is the current user able to use the docker group without a new login?
_docker_user_in_group() {
    getent group docker 2>/dev/null | cut -d: -f4 | tr ',' '\n' | grep -qx "${USER:-$(id -un)}"
}

install_docker() {
    log_step "Installing Docker (opt-in)..."

    case "${OS:-}" in
        macos)
            if command_exists docker; then
                log_success "Docker already installed"
                return 0
            fi
            if is_dry_run; then
                log_dry_run "Would run: brew install --cask docker (Docker Desktop)"
                return 0
            fi
            if ! command_exists brew; then
                log_warning "Homebrew not found; install Docker Desktop manually"
                return 1
            fi
            brew install --cask docker || { log_warning "Docker Desktop install failed"; return 1; }
            log_success "Docker Desktop installed"
            log_info "Open Docker.app once to finish setup and start the daemon"
            ;;
        ubuntu)
            if command_exists docker; then
                log_success "Docker already installed"
            elif is_dry_run; then
                log_dry_run "Would run: sudo apt install -y docker.io"
            else
                sudo apt-get install -y docker.io || { log_warning "Docker install failed"; return 1; }
                log_success "Docker installed"
            fi

            if is_dry_run; then
                log_dry_run "Would run: sudo systemctl enable --now docker"
            else
                sudo systemctl enable --now docker 2>/dev/null \
                    || log_info "Could not enable the docker service; run: sudo systemctl enable --now docker"
            fi

            # Group membership lets you run docker without sudo, but it is
            # root-equivalent, so ask even though the flag was passed.
            local user="${USER:-$(id -un)}"
            if _docker_user_in_group; then
                log_info "$user is already in the docker group"
            elif is_dry_run; then
                log_dry_run "Would run: sudo usermod -aG docker $user (after confirmation)"
            elif [[ "${SKIP_CONFIRMATION:-false}" == "true" ]] \
                || confirm "Add $user to the docker group? (grants root-equivalent access)" "n"; then
                sudo usermod -aG docker "$user"
                log_success "Added $user to the docker group"
                log_info "Log out and back in (or run: newgrp docker) for this to take effect"
            else
                log_info "Skipped. Use 'sudo docker ...' or add yourself later: sudo usermod -aG docker $user"
            fi
            ;;
        *)
            log_warning "Docker install is not supported on '${OS:-unknown}'; skipping"
            return 1
            ;;
    esac
}
