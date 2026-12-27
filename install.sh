#!/usr/bin/env bash
# Tab Share Extension Setup Script
set -e

echo "========================================="
echo "       Tab Share Extension Setup"
echo "========================================="
echo ""

# Helper to read interactive input even if running via pipe (curl | bash)
prompt_read() {
    local prompt="$1"
    if [ -t 0 ]; then
        read -p "$prompt" "$2"
    elif [ -e /dev/tty ]; then
        read -p "$prompt" "$2" < /dev/tty
    else
        read -p "$prompt" "$2"
    fi
}

# Verify required CLI tools
for cmd in python3 jq git; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: Required dependency '$cmd' is not installed."
        exit 1
    fi
done

TARGET="$(echo "$1" | tr '[:upper:]' '[:lower:]')"

case "$TARGET" in
    chrome|chromium) TARGET="chrome" ;;
    firefox|both) ;;
    "")
        echo "Which browser would you like to install Tab Share for?"
        echo "  1) Chrome / Chromium"
        echo "  2) Firefox"
        echo "  3) Both"
        prompt_read "Select an option [1-3]: " OPTION
        
        case "$OPTION" in
            1) TARGET="chrome" ;;
            2) TARGET="firefox" ;;
            3) TARGET="both" ;;
            *) echo "Invalid option."; exit 1 ;;
        esac
        ;;
    *)
        echo "Error: Invalid target '$1'. Options: chrome, firefox, both"
        exit 1
        ;;
esac

# Determine if we need to clone (if running via curl, we aren't in a git repo)
if [ ! -f "chromium/manifest.json" ] && [ ! -f "firefox/manifest.json" ]; then
    DEFAULT_DIR="$HOME/.kiro/tab-share"
    prompt_read "Where would you like to install Tab Share? [$DEFAULT_DIR]: " INSTALL_DIR
    INSTALL_DIR=${INSTALL_DIR:-$DEFAULT_DIR}
    
    if [ -d "$INSTALL_DIR" ]; then
        echo "Directory $INSTALL_DIR already exists."
    else
        echo "Cloning tab-share repository..."
        git clone https://github.com/yoavdim/tab-share.git "$INSTALL_DIR"
    fi
    cd "$INSTALL_DIR"
fi

export TS_DIR="$(pwd)"

install_chrome() {
    echo ""
    echo "--- Chrome / Chromium Setup ---"
    echo "1. In Chrome, navigate to: chrome://extensions"
    echo "2. Enable 'Developer mode' (top right)"

    if [ -d "$HOME/snap/chromium" ]; then
        echo "   (Snap Chromium detected, copying extension to accessible path...)"
        mkdir -p "$HOME/snap/chromium/common/tab_share_extension"
        cp -rL "$TS_DIR/chromium/"* "$HOME/snap/chromium/common/tab_share_extension/"
        echo "3. Click 'Load unpacked' and select this folder: $HOME/snap/chromium/common/tab_share_extension"
    else
        echo "3. Click 'Load unpacked' and select this folder: $TS_DIR/chromium"
    fi

    echo "4. Copy the 32-character Extension ID that appears."
    echo ""

    prompt_read "Paste the Extension ID here: " EXT_ID

    if [ -z "$EXT_ID" ]; then
        echo "Aborting Chrome setup."
    else
        if [ -d "$HOME/snap/chromium" ]; then
            bash "$TS_DIR/chromium/install_snap.sh" "$EXT_ID"
        else
            TMP_MANIFEST="$(mktemp)"
            HOST_PATH="$TS_DIR/chromium/native_host.py"
            chmod +x "$HOST_PATH"
            jq --arg path "$HOST_PATH" --arg origin "chrome-extension://$EXT_ID/" \
              '.path = $path | .allowed_origins = [$origin]' \
              "$TS_DIR/chromium/tab_share.json" > "$TMP_MANIFEST"
            
            if [ "$(uname)" = "Darwin" ]; then
              AS="$HOME/Library/Application Support"
              BASES=("$AS/Google/Chrome" "$AS/Chromium" "$AS/Microsoft Edge" "$AS/BraveSoftware/Brave-Browser")
            else
              BASES=("$HOME/.config/google-chrome" "$HOME/.config/chromium" "$HOME/.config/microsoft-edge" "$HOME/.config/BraveSoftware/Brave-Browser")
            fi
            for base in "${BASES[@]}"; do
              if [ -d "$base" ]; then
                mkdir -p "$base/NativeMessagingHosts"
                cp "$TMP_MANIFEST" "$base/NativeMessagingHosts/tab_share.json"
                echo "✓ Registered native host in $base/NativeMessagingHosts"
              fi
            done
            rm -f "$TMP_MANIFEST"
        fi
        echo "Chrome Tab Share installation scripts completed."
        echo "Please RELOAD the extension in chrome://extensions to finish setup."
    fi
}

# Signed Firefox build, attached to every GitHub release under a fixed name.
XPI_URL="https://github.com/yoavdim/tab-share/releases/latest/download/tab-share.xpi"

install_firefox() {
    echo ""
    echo "--- Firefox Setup ---"
    local SNAP=""
    [ -d "$HOME/snap/firefox" ] && SNAP=1

    # 1. Native messaging host (the extension talks to it; it serves the HTTP API)
    chmod +x "$TS_DIR/firefox/native_host.py"
    if [ -n "$SNAP" ]; then
        echo "   (Snap Firefox detected, staging files for snap access...)"
        # Snap Firefox can only execute files under its common dir, and reads native
        # messaging hosts from there, NOT from ~/.mozilla/native-messaging-hosts.
        cp "$TS_DIR/firefox/native_host.py" "$HOME/snap/firefox/common/native_host.py"
        chmod +x "$HOME/snap/firefox/common/native_host.py"
        HOST_PATH="$HOME/snap/firefox/common/native_host.py"
        NMH_DIR="$HOME/snap/firefox/common/.mozilla/native-messaging-hosts"
    elif [ "$(uname)" = "Darwin" ]; then
        HOST_PATH="$TS_DIR/firefox/native_host.py"
        NMH_DIR="$HOME/Library/Application Support/Mozilla/NativeMessagingHosts"
    else
        HOST_PATH="$TS_DIR/firefox/native_host.py"
        NMH_DIR="$HOME/.mozilla/native-messaging-hosts"
    fi
    mkdir -p "$NMH_DIR"
    jq --arg path "$HOST_PATH" '.path = $path' \
      "$TS_DIR/firefox/tab_share.json" > "$NMH_DIR/tab_share.json"
    echo "✓ Registered native host in $NMH_DIR"

    # 2. The extension: signed .xpi from the latest release (installs permanently)
    if [ -n "$SNAP" ]; then XPI_DIR="$HOME/snap/firefox/common"; else XPI_DIR="$TS_DIR/web-ext-artifacts"; fi
    XPI="$XPI_DIR/tab-share.xpi"
    mkdir -p "$XPI_DIR"
    if command -v curl >/dev/null 2>&1 && curl -fsSL -o "$XPI" "$XPI_URL"; then
        echo "✓ Downloaded signed extension: $XPI"
        if [ "$(uname)" = "Darwin" ]; then
            open -a Firefox "$XPI" || true
        elif command -v firefox >/dev/null 2>&1; then
            (firefox "$XPI" >/dev/null 2>&1 &) || true
        fi
        echo "1. In Firefox, click 'Add' in the install prompt."
        echo "   (No prompt? Open about:addons > gear icon > 'Install Add-on From File' > $XPI)"
        echo "2. If you had loaded Tab Share as a temporary add-on before, remove it in about:debugging."
    else
        rm -f "$XPI"
        echo "Could not download the signed extension ($XPI_URL)."
        echo "Falling back to a temporary add-on (removed when Firefox restarts):"
        if [ -n "$SNAP" ]; then
            mkdir -p "$HOME/snap/firefox/common/tab_share_extension"
            # -L: firefox/policy.json is a symlink to ../policy.json; copy the real file.
            cp -rL "$TS_DIR/firefox/"* "$HOME/snap/firefox/common/tab_share_extension/"
            MANIFEST="$HOME/snap/firefox/common/tab_share_extension/manifest.json"
        else
            MANIFEST="$TS_DIR/firefox/manifest.json"
        fi
        echo "1. Open about:debugging#/runtime/this-firefox in Firefox"
        echo "2. Click 'Load Temporary Add-on' and select: $MANIFEST"
    fi
    echo ""
    echo "Verify Firefox connection with: curl -s http://localhost:8765/tabs | jq"
}

if [[ "$TARGET" == "chrome" || "$TARGET" == "both" ]]; then
    install_chrome
fi

if [[ "$TARGET" == "firefox" || "$TARGET" == "both" ]]; then
    install_firefox
fi

echo ""
echo "Setup complete!"
