#!/bin/sh
# foks installer: installs system-wide to /usr/bin when it can get root (running
# as root, or via sudo/doas), otherwise falls back to ~/.bin and adds that to PATH
# in your shell rc file. Set FOKS_INSTALL_DIR to force a specific directory.

set -eu

main() {

	version=0.0.20

	# Ideally we want to use curl, but on some installs we
	# only have wget. Detect and use what's available.
	CURL=
	if command -v curl >/dev/null 2>&1; then
		CURL="curl -fsSL"
	elif command -v wget >/dev/null 2>&1; then
		CURL="wget -q -O-"
	fi
	if [ -z "$CURL" ]; then
		echo "The installer needs either curl or wget to download files."
		echo "Please install either curl or wget to proceed."
		exit 1
	fi

	arch=$(uname -m)
	if [ "$arch" = "x86_64" ]; then
		arch="amd64"
	elif [ "$arch" = "aarch64" ]; then
		arch="arm64"
	else
		echo "Unsupported architecture: $arch"
		echo "This script only supports x86_64 (amd64) and aarch64 (arm64)."
		exit 1
	fi
	echo "Detected architecture: $arch"

	# Work out whether we can run privileged commands, and if so, how.
	# If not, fall back to a per-user install in ~/.bin.
	SUDO=
	USER_INSTALL=0
	if [ -n "${FOKS_INSTALL_DIR:-}" ]; then
		install_dir=$FOKS_INSTALL_DIR
	elif [ "$(id -u)" = 0 ]; then
		install_dir=/usr/bin
	elif command -v sudo >/dev/null 2>&1 && sudo -v 2>/dev/null; then
		SUDO="sudo"
		install_dir=/usr/bin
	elif command -v doas >/dev/null 2>&1 && doas true 2>/dev/null; then
		SUDO="doas"
		install_dir=/usr/bin
	else
		echo "No root access (not root, and sudo/doas unavailable or not permitted)."
		echo "Falling back to a per-user install in ~/.bin."
		install_dir="$HOME/.bin"
		USER_INSTALL=1
	fi
	echo "Installing to ${install_dir}"

	$SUDO mkdir -p "$install_dir" || {
		echo "Failed to create ${install_dir}."
		exit 1
	}

	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	cd "$tmp"
	echo "Downloading foks version $version..."

	$CURL "https://github.com/foks-proj/go-foks/releases/download/v${version}/foks-${version}.musl.linux.${arch}.gz" > foks.gz || {
		echo "Failed to download foks. Please check your internet connection or the URL."
		exit 1
	}
	echo "Download complete. Extracting foks..."
	gunzip foks.gz || {
		echo "Failed to extract foks. Please check if gunzip is installed."
		exit 1
	}
	chmod +x foks
	echo "Moving foks to ${install_dir}..."
	$SUDO mv -f foks "${install_dir}/foks" || {
		echo "Failed to move foks to ${install_dir}. Please check your permissions."
		exit 1
	}
	if [ ! -e "${install_dir}/git-remote-foks" ] && [ ! -L "${install_dir}/git-remote-foks" ]; then
		echo "Creating symlink for git-remote-foks..."
		(cd "${install_dir}" && $SUDO ln -s foks git-remote-foks) || {
			echo "Failed to create symlink for git-remote-foks. Please check your permissions."
			exit 1
		}
	fi

	# For a per-user install, add install_dir to PATH in the shell rc file (once).
	rc=
	if [ "$USER_INSTALL" = 1 ]; then
	case "${SHELL:-}" in
		*/zsh) rc="$HOME/.zshrc" ;;
		*)     rc="$HOME/.bashrc" ;;
	esac
	marker="# added by foks installer"
	if [ -f "$rc" ] && grep -qF "$marker" "$rc"; then
		echo "PATH entry already present in ${rc}."
	else
		echo "Adding ${install_dir} to PATH in ${rc}..."
		{
			echo ""
			echo "$marker"
			echo "case \":\$PATH:\" in *\":${install_dir}:\"*) ;; *) export PATH=\"${install_dir}:\$PATH\" ;; esac"
		} >> "$rc"
	fi
	export PATH="${install_dir}:$PATH"
	fi

	# Start the foks agent if systemd is PID 1 (foks uses a user-level service).
	if [ "$(ps -p 1 -o comm= 2>/dev/null)" = systemd ]; then
		echo 'Starting foks service (you can stop it with `foks ctl stop`)...'
		"${install_dir}/foks" ctl start || echo "Could not start the foks service; you can try 'foks ctl start' later."
	fi

	echo "foks installation complete."
	if [ -n "$rc" ]; then
		echo "Open a new shell (or run: . ${rc}) so foks is on your PATH."
	fi
	echo "To verify the installation, run: foks version -v"
}

main
