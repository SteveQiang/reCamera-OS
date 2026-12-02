#!/bin/bash

# Define build target and Docker image name
# (provide default if not passed)
TARGET=${1:-"sg2002_recamera_emmc"}
IMAGE_NAME="recamera-os-builder"
DOCKERFILE=".devcontainer/Dockerfile"
# Determine absolute project root (script location) so script can be run from anywhere
PROJECT_ROOT=$(cd "$(dirname "$0")" && pwd)
APP_SRC_HOST=${RECAMERA_APP_SOURCE:-"$(dirname "$PROJECT_ROOT")/reweb-app-src-309fb28"}
if [ ! -d "$APP_SRC_HOST/solutions/supervisor" ]; then
    echo "Error: clean app source missing at $APP_SRC_HOST"
    exit 1
fi

# Check Dockerfile exists
if [ ! -f "$DOCKERFILE" ]; then
    echo "Error: Dockerfile '$DOCKERFILE' not found."
    exit 1
fi

# Build image if missing
if ! docker image inspect "$IMAGE_NAME" &>/dev/null; then
    echo "Build image '$IMAGE_NAME' not found, building..."
    docker build -t "$IMAGE_NAME" -f "$DOCKERFILE" .
    if [ $? -ne 0 ]; then
        echo "Error: Docker image build failed."
        exit 1
    fi
else
    echo "Build image '$IMAGE_NAME' already exists."
fi

echo "============================================="
echo "Starting build inside Docker container (non-root user)..."
echo "Project directory: $PROJECT_ROOT"
echo "Build target: $TARGET"
echo "============================================="

# Run Docker container and execute build
# --rm: auto remove container
# -it: interactive logs
HOST_UID=${SUDO_UID:-$(id -u)}
HOST_GID=${SUDO_GID:-$(id -g)}
HOST_UNAME=${SUDO_USER:-${USER:-hostuser}}
OUTPUT_HOST="$RECAMERA_BUILD_OUTPUT"
if [ -z "$OUTPUT_HOST" ]; then OUTPUT_HOST="$PROJECT_ROOT/output"; fi
# GCC16 riscv64-musl toolchain root for the Node 26 build (mounted at /opt/toolchains)
TOOLCHAINS_HOST="$RECAMERA_TOOLCHAINS"
if [ -z "$TOOLCHAINS_HOST" ]; then TOOLCHAINS_HOST="$PROJECT_ROOT/toolchains"; fi
TOOLCHAIN_MOUNT=""
if [ -d "$TOOLCHAINS_HOST" ]; then
    TOOLCHAIN_MOUNT="-v $TOOLCHAINS_HOST:/opt/toolchains"
    echo "Toolchain root mounted: $TOOLCHAINS_HOST -> /opt/toolchains"
fi
mkdir -p "$OUTPUT_HOST" "$PROJECT_ROOT/output"
DOCKER_HOME_DIR="$OUTPUT_HOST/.docker_home"
mkdir -p "$DOCKER_HOME_DIR"

docker run --rm \
    -e HOST_UID=$HOST_UID -e HOST_GID=$HOST_GID -e HOST_UNAME=$HOST_UNAME \
    -e HOME=/home/$HOST_UNAME \
    -e GIT_DISCOVERY_ACROSS_FILESYSTEM=1 \
    -e RECAMERA_APP_COMMIT="$RECAMERA_APP_COMMIT" \
    -v "$PROJECT_ROOT":/work \
    -v "$OUTPUT_HOST":/work/output \
    -v "$APP_SRC_HOST":/appsrc:ro \
    $TOOLCHAIN_MOUNT \
    -v "$DOCKER_HOME_DIR":/home/$HOST_UNAME \
    --workdir /work \
    "$IMAGE_NAME" \
    bash -c "
set -e
# Create matching user (idempotent)
if ! id \"$HOST_UNAME\" >/dev/null 2>&1; then
        groupadd -g $HOST_GID $HOST_UNAME 2>/dev/null || true
        useradd -m -u $HOST_UID -g $HOST_GID -s /bin/bash $HOST_UNAME 2>/dev/null || true
fi
chown -R $HOST_UID:$HOST_GID /home/$HOST_UNAME || true
mkdir -p /work/output || true
chown -R $HOST_UID:$HOST_GID /work/output || true
echo '>>> Using user:'
id "$HOST_UNAME"

cat > /tmp/inner_build.sh <<'EOF_INNER'
#!/bin/bash
set -e
export GIT_DISCOVERY_ACROSS_FILESYSTEM=1
echo '>>> Preflight: Python availability...'
if ! command -v python >/dev/null 2>&1; then
    echo 'Error: python command not found (python3 required)'; exit 2; fi
if ! command -v pkg-config >/dev/null 2>&1; then
    echo 'Error: missing pkg-config (rebuild image)'; exit 2; fi
python - <<'PYEOF'
import importlib,sys
missing=[]
for m in ['jinja2','yaml']:
        try: importlib.import_module(m)
        except Exception: missing.append(m)
if missing:
        print('Error: missing Python deps:', ','.join(missing))
        sys.exit(3)
PYEOF
echo '>>> 0. Configure Git safe.directory...'
git config --global --add safe.directory /work
find output -maxdepth 4 -type d -name .git 2>/dev/null | while read g; do
    repo_dir=$(dirname "$g"); git config --global --add safe.directory /work/$repo_dir || true; done
echo '>>> 1. Verify pinned submodules...'
git submodule status --recursive > /tmp/submodule-status.txt
if grep -Eq '^[-+U]' /tmp/submodule-status.txt; then
    echo 'Error: a submodule is missing or differs from the pinned commit'
    cat /tmp/submodule-status.txt
    exit 1
fi
echo '>>> 2. Start building target: ${TARGET}...'
make ${TARGET}
echo '>>> Build finished. Artifacts at output/${TARGET}.'
EOF_INNER

chmod +x /tmp/inner_build.sh
# Prefer sudo if present else su
# sudo switches users, which resets the environment (env_reset) and would drop
# RECAMERA_APP_COMMIT; forward it explicitly so build.sh can verify the app
# source against the right app-source manifest and embed the right provenance.
if command -v sudo >/dev/null 2>&1; then
    sudo -u $HOST_UNAME env RECAMERA_APP_COMMIT=$RECAMERA_APP_COMMIT /tmp/inner_build.sh
else
    su -s /bin/bash -c /tmp/inner_build.sh $HOST_UNAME
fi
"

# 检查上一个命令的退出状态
if [ $? -eq 0 ]; then
    echo "============================================="
    echo "Build succeeded!"
    echo "============================================="
else
    echo "============================================="
    echo "Build failed."
    echo "============================================="
    exit 1
fi
