#!/bin/bash
# Usage: ./docker_build_run_project.sh [WITH_OLLAMA=true]
#
# Builds a project-specific image on top of the authenticated Claude base image.
# Installs flashinfer-bench dependencies and runs the container with project mounts.
#
# Prerequisites:
#   1. The authenticated base image must exist. Create it by running:
#      ./docker_build_run_with_claude.sh
#      # Authenticate Claude inside the container
#      ./docker_load_and_run_base.sh save
#
# If WITH_OLLAMA=true, the script will setup Ollama and use the llmnet network.

set -e

DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)
cd "$DIR"

MY_UID=$(id -u)
MY_GID=$(id -g)
MY_UNAME=$(id -un)

# Base image configuration (authenticated Claude base)
BASE_IMAGE_NAME="nvcr-pytorch:25.09-py3-claude-authenticated"
IMAGE_TAR_DIR="${HOME}/scratch/docker-images"
IMAGE_TAR_PATH="${IMAGE_TAR_DIR}/nvcr-pytorch-25.09-py3-claude-authenticated.tar.gz"

# Project-specific image name
PROJECT_IMAGE="flashinfer-bench:latest"

# Ensure .cursor-server directory exists
mkdir -p ${DIR}/.cursor-server
LINK=$(realpath --relative-to="/home/${MY_UNAME}" "$DIR" -s)

# Function to ensure base image is available
ensure_base_image() {
    # Check if authenticated base image exists in docker
    if [ -n "$(docker images -q ${BASE_IMAGE_NAME} 2>/dev/null)" ]; then
        echo "Authenticated base image found: ${BASE_IMAGE_NAME}"
        return 0
    fi

    # Try to load from tar file
    if [ -f "${IMAGE_TAR_PATH}" ]; then
        echo "Loading authenticated base image from ${IMAGE_TAR_PATH}..."
        docker load < "${IMAGE_TAR_PATH}"
        echo "Base image loaded successfully"
        return 0
    fi

    echo "ERROR: Authenticated base image not found!"
    echo ""
    echo "The authenticated Claude base image is required."
    echo "To create it, run:"
    echo "  1. ./docker_build_run_with_claude.sh"
    echo "  2. Inside container: run 'claude' and authenticate via OAuth"
    echo "  3. In another terminal: ./docker_load_and_run_base.sh save"
    echo ""
    exit 1
}

# Ensure base image is available
ensure_base_image

# Build project-specific image if it doesn't exist
if [ -z "$(docker images -q ${PROJECT_IMAGE})" ]; then
    echo "Building project image: ${PROJECT_IMAGE}"
    FILE=dev.dockerfile.project

    echo "FROM ${BASE_IMAGE_NAME}" > $FILE

    # Link cursor-server directory
    echo "  USER root" >> $FILE
    echo "  RUN mkdir -p /home/scratch.${MY_UNAME}_gpu/code/github/guyk1971/flashinfer-bench/env_scripts" >> $FILE
    echo "  RUN ln -sf ${LINK}/.cursor-server /home/${MY_UNAME}/.cursor-server 2>/dev/null || true" >> $FILE
    echo "  USER ${MY_UNAME}" >> $FILE

    # Install flashinfer-bench dependencies
    echo "  RUN pip install --no-cache-dir pydantic>=2.0.0 safetensors>=0.5.0" >> $FILE
    echo "  RUN pip install --no-cache-dir flashinfer-python>=0.3.1" >> $FILE
    echo "  RUN pip install --no-cache-dir apache-tvm-ffi>=0.1.2" >> $FILE
    echo "  RUN pip install --no-cache-dir triton" >> $FILE

    echo "  WORKDIR $DIR/.." >> $FILE

    # CMD: Start D-Bus and keyring, install project in editable mode, then bash
    cat >> $FILE << 'DOCKERFILE_CMD'
  CMD ["/bin/bash", "-c", "eval $(dbus-launch --sh-syntax) && echo '' | gnome-keyring-daemon --unlock --components=secrets 2>/dev/null; export $(gnome-keyring-daemon --start --components=secrets 2>/dev/null); pip install -e . --quiet 2>/dev/null || true; exec /bin/bash"]
DOCKERFILE_CMD

    docker buildx build -f $FILE -t ${PROJECT_IMAGE} .
    echo "Project image built successfully: ${PROJECT_IMAGE}"
else
    echo "Project image already exists: ${PROJECT_IMAGE}"
fi

# Mount configurations
CODE_FOLDER=/home/${MY_UNAME}/code/github/clones/flashinfer-trace
MOUNT_CODE_FOLDER=""
if [ -d "${CODE_FOLDER}" ]; then
    MOUNT_CODE_FOLDER="--mount type=bind,source=${CODE_FOLDER},target=${CODE_FOLDER}"
fi

# Claude Code authentication: pass ANTHROPIC_API_KEY if set on host (optional)
CLAUDE_ENV_VARS=""
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    CLAUDE_ENV_VARS="-e ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY}"
fi

# Parse WITH_OLLAMA argument (default: false)
WITH_OLLAMA=false
if [[ "$1" == "WITH_OLLAMA="* ]]; then
    WITH_OLLAMA="${1#WITH_OLLAMA=}"
    shift
fi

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

echo ""
echo "Starting flashinfer-bench container..."
echo "Claude Code should already be authenticated from the base image."
echo ""

docker run \
    --gpus "device=all" \
    $NETWORK_ARG \
    --ipc=host --ulimit memlock=-1 --ulimit stack=67108864 -it --rm \
    --mount type=bind,source=${DIR}/..,target=${DIR}/.. \
    ${MOUNT_CODE_FOLDER} \
    ${CLAUDE_ENV_VARS} \
    --shm-size=8g \
    ${PROJECT_IMAGE}

cd - > /dev/null
