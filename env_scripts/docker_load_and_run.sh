#!/bin/bash
# Usage: ./docker_load_and_run.sh [COMMAND] [OPTIONS]
#
# Commands:
#   run    - Load image from tar (if not in docker) and run container (default)
#   save   - Commit a running container and save to tar file
#   help   - Show this help message
#
# This script is designed for cluster environments where:
# - You get different nodes each time
# - Your home folder is shared storage across nodes
# - You want to persist a pre-built Docker image (saves build time)
#
# IMPORTANT: Claude Code authentication requires ANTHROPIC_API_KEY environment variable.
# OAuth tokens are stored in system keyring which is NOT preserved by docker commit.
#
# Workflow:
#   1. First time: Run docker_build_run.sh, then ./docker_load_and_run.sh save
#   2. On any node: export ANTHROPIC_API_KEY=sk-ant-... && ./docker_load_and_run.sh run

set -e

DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)
cd "$DIR"

MY_UID=$(id -u)
MY_GID=$(id -g)
MY_UNAME=$(id -un)

# Configuration - customize IMAGE_BASE for different projects
# All other IMAGE_* variables derive from IMAGE_BASE
IMAGE_BASE="flashinfer-bench"
IMAGE_NAME="${IMAGE_BASE}:authenticated"
IMAGE_TAR_DIR="${HOME}/scratch/docker-images"
IMAGE_TAR_PATH="${IMAGE_TAR_DIR}/${IMAGE_BASE}-authenticated.tar.gz"

# Mount configurations (same as docker_build_run.sh)
CODE_FOLDER=/home/${MY_UNAME}/code/github/clones/flashinfer-trace
MOUNT_CODE_FOLDER="--mount type=bind,source=${CODE_FOLDER},target=${CODE_FOLDER}"

# Claude Code authentication: ANTHROPIC_API_KEY is REQUIRED for container use
# OAuth tokens are stored in system keyring which is NOT preserved by docker commit
# Get API key from: https://console.anthropic.com/settings/keys
CLAUDE_ENV_VARS=""
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    CLAUDE_ENV_VARS="-e ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY}"
else
    echo "WARNING: ANTHROPIC_API_KEY not set. Claude Code will require authentication."
    echo "To avoid this, export ANTHROPIC_API_KEY=sk-ant-... before running."
    echo ""
fi

show_help() {
    echo "Usage: $0 [COMMAND] [OPTIONS]"
    echo ""
    echo "Commands:"
    echo "  run              Load image and run container (default)"
    echo "  save             Commit running container and save to tar"
    echo "  help             Show this help message"
    echo ""
    echo "Options for 'run':"
    echo "  WITH_OLLAMA=true    Enable Ollama setup"
    echo ""
    echo "Configuration:"
    echo "  Image name: ${IMAGE_NAME}"
    echo "  Image tar:  ${IMAGE_TAR_PATH}"
    echo ""
    echo "Workflow:"
    echo "  1. First time setup (build and save image):"
    echo "     ./docker_build_run.sh              # Build and run base image"
    echo "     # In another terminal:"
    echo "     ./docker_load_and_run.sh save      # Save image to tar"
    echo ""
    echo "  2. On any cluster node:"
    echo "     export ANTHROPIC_API_KEY=sk-ant-...  # Required for Claude Code"
    echo "     ./docker_load_and_run.sh run         # Load and run"
    echo ""
    echo "NOTE: Claude Code authentication requires ANTHROPIC_API_KEY."
    echo "      Get your API key from: https://console.anthropic.com/settings/keys"
}

load_image() {
    # Check if image already exists in local docker
    if [ -n "$(docker images -q ${IMAGE_NAME} 2>/dev/null)" ]; then
        echo "Image ${IMAGE_NAME} already loaded in docker"
        return 0
    fi

    # Check if tar file exists
    if [ ! -f "${IMAGE_TAR_PATH}" ]; then
        echo "ERROR: Image tar not found at ${IMAGE_TAR_PATH}"
        echo "Run './docker_build_run.sh' first, authenticate Claude, then run './docker_load_and_run.sh save'"
        exit 1
    fi

    echo "Loading image from ${IMAGE_TAR_PATH}..."
    echo "This may take a few minutes for large images..."
    docker load < "${IMAGE_TAR_PATH}"
    echo "Image loaded successfully"
}

run_container() {
    # Parse WITH_OLLAMA argument
    WITH_OLLAMA=false
    for arg in "$@"; do
        if [[ "$arg" == "WITH_OLLAMA="* ]]; then
            WITH_OLLAMA="${arg#WITH_OLLAMA=}"
        fi
    done

    # Only run Ollama setup if WITH_OLLAMA is true
    if [[ "$WITH_OLLAMA" == "true" || "$WITH_OLLAMA" == "True" ]]; then
        docker network inspect llmnet >/dev/null 2>&1 || docker network create llmnet

        MODEL_NAME=qwen3:8b
        docker run -d --rm --gpus all --name ollama --network llmnet -p 11434:11434 ollama/ollama

        until curl -s http://localhost:11434 | grep -q 'Ollama'; do
            echo "Waiting for Ollama to be ready..."
            sleep 1
        done

        docker exec -it ollama ollama pull ${MODEL_NAME}
    fi

    # Network argument
    NETWORK_ARG=""
    if [[ "$WITH_OLLAMA" == "true" || "$WITH_OLLAMA" == "True" ]]; then
        NETWORK_ARG="--network llmnet"
    fi

    echo "Starting container from ${IMAGE_NAME}..."
    # Start D-Bus and gnome-keyring for Claude Code OAuth token access
    # The saved image should have credentials in ~/.claude/.credentials.json
    docker run \
        --gpus "device=all" \
        $NETWORK_ARG \
        --ipc=host --ulimit memlock=-1 --ulimit stack=67108864 -it --rm \
        --mount type=bind,source=${DIR}/..,target=${DIR}/.. \
        ${MOUNT_CODE_FOLDER} \
        ${CLAUDE_ENV_VARS} \
        --shm-size=8g \
        ${IMAGE_NAME} \
        /bin/bash -c 'eval $(dbus-launch --sh-syntax) && \
            echo "" | gnome-keyring-daemon --unlock --components=secrets 2>/dev/null; \
            export $(gnome-keyring-daemon --start --components=secrets 2>/dev/null); \
            pip install -e . --quiet 2>/dev/null || true; \
            exec /bin/bash'
}

save_image() {
    # Find running container (check both :latest and :authenticated tags)
    CONTAINER_ID=$(docker ps --filter "ancestor=${IMAGE_BASE}:latest" --filter "ancestor=${IMAGE_NAME}" -q | head -1)
    
    if [ -z "$CONTAINER_ID" ]; then
        echo "ERROR: No running ${IMAGE_BASE} container found"
        echo ""
        echo "Make sure you have a container running from docker_build_run.sh"
        echo "You can check running containers with: docker ps"
        exit 1
    fi

    echo "Found running container: ${CONTAINER_ID}"
    
    # Create output directory if needed
    mkdir -p "${IMAGE_TAR_DIR}"

    # Commit the container
    echo "Committing container to ${IMAGE_NAME}..."
    docker commit "${CONTAINER_ID}" "${IMAGE_NAME}"

    # Save to tar.gz
    echo "Saving image to ${IMAGE_TAR_PATH}..."
    echo "This may take several minutes for large images..."
    docker save "${IMAGE_NAME}" | gzip > "${IMAGE_TAR_PATH}"

    # Show size
    SIZE=$(du -h "${IMAGE_TAR_PATH}" | cut -f1)
    echo ""
    echo "Done! Image saved to: ${IMAGE_TAR_PATH}"
    echo "Image size: ${SIZE}"
    echo ""
    echo "You can now run './docker_load_and_run.sh run' on any cluster node"
}

# Main command dispatch
COMMAND="${1:-run}"
shift 2>/dev/null || true

case "$COMMAND" in
    run)
        load_image
        run_container "$@"
        ;;
    save)
        save_image
        ;;
    help|--help|-h)
        show_help
        ;;
    *)
        echo "Unknown command: $COMMAND"
        echo ""
        show_help
        exit 1
        ;;
esac
