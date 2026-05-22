set dotenv-load
set windows-powershell := true

HOME_DIR := env_var_or_default('HOME', env_var('USERPROFILE'))

# Put pnpm and mise tools to PATH
export PATH := HOME_DIR + '/.cargo/bin' + PATH_VAR_SEP + justfile_directory() + '/node_modules/.bin' + PATH_VAR_SEP + justfile_directory() + '/.mise/shims' + PATH_VAR_SEP + env_var('PATH')

# Uncomment these if you do not already use mise, if you do not have it configured in your shell or $PATH.
# This will run an isolated, local mise environment, exclusive to this project.

# export MISE_CONFIG_DIR := justfile_directory() + '/.mise'
# export MISE_DATA_DIR := justfile_directory() + '/.mise'

@default:
  just --list --unsorted

# setup build environment
[windows]
setup: _pre-setup && _post-setup
    # install devtools
    if (Get-Command mise -ErrorAction SilentlyContinue) { mise install } else { Write-Warning "mise is installed but not available in the current shell. Restart your shell and run `just setup` again if you need mise-managed tool versions." }

    corepack pnpm install

[unix]
setup: _pre-setup && _post-setup
    # install devtools
    -mise install

    corepack pnpm install

# OS-specific setup
[windows]
_pre-setup:
    #!powershell -nop
    winget install mise
[linux]
_pre-setup:
[macos]
_pre-setup:

[windows]
_post-setup:
[linux]
_post-setup:
[macos]
_post-setup:
    # Add required Rust targets for universal macOS builds
    rustup target add x86_64-apple-darwin 2>/dev/null || true
    rustup target add aarch64-apple-darwin 2>/dev/null || true

# Run live-reload dev server
dev:
    corepack pnpm exec tauri dev

# Run vite dev server (will not work without tauri, do not run directly)
vite-dev:
    corepack pnpm exec vite

lint:
    corepack pnpm exec eslint .

# Preview production build
vite-preview:
    corepack pnpm exec vite preview

# Build frontend
[windows]
frontend-build: sync-version
    corepack pnpm exec tsc --build
    corepack pnpm exec vite build
[unix]
frontend-build: sync-version
    corepack pnpm exec tsc --build .
    corepack pnpm exec vite build

[windows]
tauri-build:
    corepack pnpm exec tauri build
[linux]
tauri-build:
    corepack pnpm exec tauri build
[macos]
tauri-build:
    corepack pnpm exec tauri build --target universal-apple-darwin

# Copy version number from package.json to Cargo.toml
sync-version:
    node scripts/sync-version.cjs

# Run Tauri CLI
tauri *ARGS:
    corepack pnpm exec tauri {{ARGS}}

test:
    corepack pnpm exec vitest

# Run tests once with verbose output
test-run:
    corepack pnpm exec vitest run --reporter=verbose

# Run tests with UI
test-ui:
    corepack pnpm exec vitest --ui

# Run simple tests only
test-simple:
    corepack pnpm exec vitest run simple

# Setup work environment for a GitHub issue
issue ISSUE_NUMBER:
    ./scripts/setup-issue-work.sh {{ISSUE_NUMBER}}

# List open issues
issues:
    gh issue list --state open --limit 20

# ===== WebUI Server Mode =====

# Build server binary with embedded frontend (single binary)
serve-build: frontend-build
    cargo build --manifest-path src-tauri/Cargo.toml --release --features webui-server

# Build and run server (full rebuild)
[windows]
serve-build-run: serve-build
    -./src-tauri/target/release/claude-code-history-viewer.exe --serve
[unix]
serve-build-run: serve-build
    -./src-tauri/target/release/claude-code-history-viewer --serve

# Run the already-built server binary (no rebuild, instant start)
[windows]
serve *ARGS:
    -./src-tauri/target/release/claude-code-history-viewer.exe --serve {{ARGS}}
[unix]
serve *ARGS:
    -./src-tauri/target/release/claude-code-history-viewer --serve {{ARGS}}

# Run server in development mode (external dist/ for hot reload)
serve-dev: frontend-build
    cargo run --manifest-path src-tauri/Cargo.toml --features webui-server -- --serve --dist dist

# ===== Rust Testing Commands =====

# Run Rust tests with cargo test
# Run Rust tests (single-threaded due to env::set_var("HOME") in tests)
rust-test:
    cargo test --manifest-path src-tauri/Cargo.toml -- --test-threads=1

# Run Rust tests with nextest (faster, parallel)
rust-nextest:
    cargo nextest run --manifest-path src-tauri/Cargo.toml

# Run Rust tests with coverage
rust-coverage:
    cargo llvm-cov nextest --manifest-path src-tauri/Cargo.toml --html

# Open Rust coverage report
rust-coverage-open:
    cargo llvm-cov nextest --manifest-path src-tauri/Cargo.toml --html --open

# Run Rust tests in CI profile
rust-test-ci:
    cargo nextest run --manifest-path src-tauri/Cargo.toml --profile ci

# Run Rust clippy lints
rust-lint:
    cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets --all-features -- -D warnings

# Check Rust formatting
rust-fmt-check:
    cargo fmt --manifest-path src-tauri/Cargo.toml --all -- --check

# Format Rust code
rust-fmt:
    cargo fmt --manifest-path src-tauri/Cargo.toml --all

# Run Rust benchmarks
rust-bench:
    cargo bench --manifest-path src-tauri/Cargo.toml

# Run Rust security audit
rust-audit:
    cargo audit --file src-tauri/Cargo.lock

# Run all Rust checks (lint, format, test)
rust-check-all: rust-fmt-check rust-lint rust-test

# Watch and run Rust tests on changes
rust-watch:
    cargo watch --workdir src-tauri -x test

# Generate Rust documentation
rust-doc:
    cargo doc --manifest-path src-tauri/Cargo.toml --no-deps --document-private-items --open

# Run property-based tests only
rust-proptest:
    cargo test --manifest-path src-tauri/Cargo.toml proptest

# Review snapshot changes (insta)
rust-snapshot-review:
    cargo insta review --manifest-path src-tauri/Cargo.toml

# Install Rust testing tools
rust-tools-install:
    cargo install cargo-nextest --locked
    cargo install cargo-llvm-cov --locked
    cargo install cargo-watch --locked
    cargo install cargo-audit --locked
    cargo install cargo-insta --locked
    cargo install cargo-mutants --locked
