#!/usr/bin/env bats
# Tests for install/docker.sh and the --with-docker flag

load test-helper

setup() {
    # docker.sh relies on the logging/confirm helpers install.sh already loaded
    # shellcheck source=../common.sh
    source "${INSTALL_DIR}/common.sh"
    # shellcheck source=../docker.sh
    source "${INSTALL_DIR}/docker.sh"
}

@test "install_docker: dry-run on ubuntu never calls sudo or apt" {
    export OS=ubuntu DRY_RUN=true
    # Fail loudly if the function tries to run privileged commands
    sudo() { echo "sudo called: $*" >&2; return 99; }
    export -f sudo
    # Pretend docker is absent so the install branch is exercised
    command_exists() { [[ "$1" != "docker" ]] && command -v "$1" >/dev/null 2>&1; }

    run install_docker
    [ "$status" -eq 0 ]
    [[ "$output" == *"Would run: sudo apt install -y docker.io"* ]]
    [[ "$output" != *"sudo called"* ]]
}

@test "install_docker: dry-run on macos only previews the cask" {
    export OS=macos DRY_RUN=true
    command_exists() { [[ "$1" != "docker" ]] && command -v "$1" >/dev/null 2>&1; }

    run install_docker
    [ "$status" -eq 0 ]
    [[ "$output" == *"brew install --cask docker"* ]]
}

@test "install_docker: unsupported OS is skipped with a warning" {
    export OS=debian DRY_RUN=true

    run install_docker
    [ "$status" -ne 0 ]
    [[ "$output" == *"not supported"* ]]
}

@test "install.sh: docker is opt-in (off by default, on with --with-docker)" {
    run grep -E '^INSTALL_DOCKER=false' "${DOTFILES_DIR}/install.sh"
    [ "$status" -eq 0 ]

    run grep -E -- '--with-docker\)' "${DOTFILES_DIR}/install.sh"
    [ "$status" -eq 0 ]
}

@test "install.sh --help documents --with-docker" {
    run "${DOTFILES_DIR}/install.sh" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--with-docker"* ]]
}
