#!/bin/bash
#
# Builds DockAnchor and assembles a runnable .app bundle in dist/.
# Pass --install to copy it to /Applications and launch it.
#
set -euo pipefail

INSTALL=0
for arg in "$@"; do
	case "$arg" in
		--install)
			INSTALL=1
			;;
		-h|--help)
			echo "Usage: $0 [--install]"
			exit 0
			;;
		*)
			echo "error: unknown option '$arg'" >&2
			echo "Usage: $0 [--install]" >&2
			exit 1
			;;
	esac
done

cd "$(dirname "$0")/.."

APP_NAME="DockAnchor"
CONFIG="release"

# --disable-sandbox is needed when building inside an already-sandboxed
# environment (SwiftPM otherwise tries to nest its own sandbox-exec and fails).
BUILD_FLAGS="-c $CONFIG --disable-sandbox"

echo "==> Building ($CONFIG)..."
swift build $BUILD_FLAGS

BIN_DIR="$(swift build $BUILD_FLAGS --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

if [[ ! -f "$BIN_PATH" ]]; then
	echo "error: built binary not found at $BIN_PATH" >&2
	exit 1
fi

APP_DIR="dist/$APP_NAME.app"
echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP_DIR/Contents/Info.plist"

if [[ ! -f Resources/AppIcon.icns ]]; then
	echo "==> AppIcon.icns missing, generating..."
	bash scripts/generate-icon.sh
fi
cp Resources/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"

SIGN_IDENTITY="DockAnchor Self-Signed"
if security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_IDENTITY"; then
	echo "==> Code signing with '$SIGN_IDENTITY' (stable identity)..."
	codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
else
	echo "==> '$SIGN_IDENTITY' not found — ad-hoc signing."
	echo "    Run scripts/setup-signing.sh once for a stable signature that"
	echo "    preserves your Accessibility permission across rebuilds."
	codesign --force --deep --sign - "$APP_DIR"
fi

codesign --verify --deep --strict "$APP_DIR"

if [[ "$INSTALL" -eq 1 ]]; then
	DEST="/Applications/$APP_NAME.app"
	STAGE="/Applications/.${APP_NAME}.app.tmp.$$"
	trap 'rm -rf "$STAGE" 2>/dev/null || true' EXIT

	echo "==> Installing to $DEST..."
	if ! cp -R "$APP_DIR" "$STAGE"; then
		echo "error: cannot write to /Applications (this is common inside a sandboxed shell)." >&2
		echo "The signed bundle is ready at: $APP_DIR" >&2
		echo "Run outside the sandbox (do not fall back to ~/Applications):" >&2
		echo "  rm -rf \"$DEST\" && cp -R \"$PWD/$APP_DIR\" /Applications/ && open \"$DEST\"" >&2
		exit 1
	fi

	if pkill -x "$APP_NAME" 2>/dev/null; then
		sleep 0.5
	fi
	rm -rf "$DEST"
	mv "$STAGE" "$DEST"
	trap - EXIT

	echo "==> Launching $DEST..."
	if ! open "$DEST"; then
		echo "error: installed to $DEST, but LaunchServices blocked 'open' (common inside a sandboxed shell)." >&2
		echo "Launch outside the sandbox with: open \"$DEST\"" >&2
		exit 1
	fi

	echo "==> Installed and launched: $DEST"
else
	echo "==> Done: $APP_DIR"
	echo "    Install to /Applications and launch:"
	echo "      rm -rf /Applications/$APP_NAME.app && cp -R \"$APP_DIR\" /Applications/ && open \"/Applications/$APP_NAME.app\""
fi
