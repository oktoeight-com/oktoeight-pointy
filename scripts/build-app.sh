#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/lib.sh"
cd "$ROOT"

swift build -c release
quit_running_app

APP="dist/$APP_NAME.app"
make_bundle .build/release/$APP_NAME "$APP" "0"

# Sign with a real certificate so macOS keeps the Accessibility permission across
# rebuilds: it ties the permission to the signature, and an ad hoc one changes every build.
IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    for candidate in "Developer ID Application" "Apple Development"; do
        if security find-identity -v -p codesigning | grep -q "\"$candidate"; then
            IDENTITY="$candidate"
            break
        fi
    done
fi
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="-"
    echo "warning: no signing certificate found, signing ad hoc. macOS will ask for Accessibility again after every build." >&2
fi
sign_app "$APP" "$IDENTITY"
echo "Built $APP $VERSION (signed with: $IDENTITY)"
