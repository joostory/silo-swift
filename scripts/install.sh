#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"${ROOT_DIR}/scripts/build-app.sh"

INSTALL_APP_DIR="${HOME}/Applications"
INSTALL_BIN_DIR="${HOME}/.local/bin"
APP_DEST="${INSTALL_APP_DIR}/Silo.app"
WRAPPER_PATH="${INSTALL_BIN_DIR}/silo-swift"

mkdir -p "${INSTALL_APP_DIR}" "${INSTALL_BIN_DIR}"
rm -rf "${APP_DEST}"
cp -R "${ROOT_DIR}/dist/Silo.app" "${APP_DEST}"
touch "${APP_DEST}"

cat > "${WRAPPER_PATH}" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-.}"
APP_BIN="${HOME}/Applications/Silo.app/Contents/MacOS/silo-swift"

if [[ ! -x "${APP_BIN}" ]]; then
    echo "silo-swift binary not found at ${APP_BIN}" >&2
    exit 1
fi

# Resolve relative path against caller's working directory
if [[ "${TARGET}" != /* && "${TARGET}" != ~* ]]; then
    TARGET="$(pwd)/${TARGET}"
fi

nohup "${APP_BIN}" "${TARGET}" >/dev/null 2>&1 &
disown 2>/dev/null || true
EOF

chmod +x "${WRAPPER_PATH}"

if [[ ! -e "${INSTALL_BIN_DIR}/silo" ]]; then
    ln -sf "${WRAPPER_PATH}" "${INSTALL_BIN_DIR}/silo"
    echo "Linked default CLI: ${INSTALL_BIN_DIR}/silo -> ${WRAPPER_PATH}"
else
    echo "Installed CLI wrapper: ${WRAPPER_PATH}"
    echo "To set silo-swift as default 'silo', run:"
    echo "  ln -sf ~/.local/bin/silo-swift ~/.local/bin/silo"
fi

echo "Done! Try running: silo-swift ."
