#!/bin/bash
# Usage: ./docker_build_run_lws.sh [WITH_OLLAMA=true]
# If WITH_OLLAMA=true, the script will setup Ollama and use the llmnet network.
# If WITH_OLLAMA=false (default) the script will use the default network.

# DIR is the directory where the script is saved (should be <project_root/scripts)
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)
cd $DIR

MY_UID=$(id -u)
MY_GID=$(id -g)
MY_UNAME=$(id -un)
# Note : based on the driver installed (see nvidia-smi) find the supported cuda version. 


# cuda:12.3.1-devel-ubuntu22.04 is the one that aligns with cuda-samples 12.3 and builds on 12.2
# BASE_IMAGE=nvcr.io/nvidia/cuda:12.3.1-devel-ubuntu22.04

# 25.01 : CUDA_DRIVER_VERSION=570.86.10 , CUDA_VERSION=12.8.0.038
# BASE_IMAGE=nvcr.io/nvidia/pytorch:25.01-py3
# 25.09 : CUDA_DRIVER_VERSION>=580 , CUDA_VERSION=13.0  (https://docs.nvidia.com/deeplearning/frameworks/pytorch-release-notes/rel-25-09.html#rel-25-09)
BASE_IMAGE=nvcr.io/nvidia/pytorch:25.09-py3


# mkdir -p ${DIR}/.vscode-server
mkdir -p ${DIR}/.cursor-server

LINK=$(realpath --relative-to="/home/${MY_UNAME}" "$DIR" -s)
IMAGE=flashinfer-bench:latest
if [ -z "$(docker images -q ${IMAGE})" ]; then
    # Create dev.dockerfile
    FILE=dev.dockerfile

    ### Pick Tensorflow / Torch based base image below
    # echo "FROM nvcr.io/nvidia/tensorflow:23.01-tf2-py3" > $FILE
    echo "FROM $BASE_IMAGE" > $FILE

    echo "  RUN apt-get update" >> $FILE
    echo "  RUN apt-get -y install nano gdb time" >> $FILE
    echo "  RUN apt-get -y install nvidia-cuda-gdb" >> $FILE
    echo "  RUN apt-get -y install sudo" >> $FILE
    # Install D-Bus and gnome-keyring for Claude Code OAuth token storage
    echo "  RUN apt-get -y install dbus dbus-x11 gnome-keyring libsecret-1-0 libsecret-tools" >> $FILE
    # Install Node.js (required for Claude Code CLI)
    echo "  RUN apt-get -y install curl" >> $FILE
    echo "  RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash -" >> $FILE
    echo "  RUN apt-get -y install nodejs" >> $FILE
    # Install Claude Code CLI globally (as root, before switching to user)
    echo "  RUN npm install -g @anthropic-ai/claude-code" >> $FILE
    # echo "  RUN apt-get -y install build-essential libgl1-mesa-dev libglu1-mesa-dev freeglut3-dev libfreeimage-dev && rm -rf /var/lib/apt/lists/*" >> $FILE

    echo "  RUN (groupadd -g $MY_GID $MY_UNAME || true) && useradd --uid $MY_UID -g $MY_GID --no-log-init --create-home $MY_UNAME && (echo \"${MY_UNAME}:password\" | chpasswd) && (echo \"${MY_UNAME} ALL=(ALL) NOPASSWD: ALL\" >> /etc/sudoers)" >> $FILE

    echo "  RUN mkdir -p $DIR" >> $FILE
    # echo "  RUN ln -s ${LINK}/.vscode-server /home/${MY_UNAME}/.vscode-server" >> $FILE
    echo "  RUN ln -s ${LINK}/.cursor-server /home/${MY_UNAME}/.cursor-server" >> $FILE
    echo "  RUN echo \"fs.inotify.max_user_watches=524288\" >> /etc/sysctl.conf" >> $FILE
    echo "  RUN sysctl -p" >> $FILE

    # echo "  WORKDIR /usr/local/cuda" >> $FILE
    # echo "  RUN git clone --branch v12.8 --depth 1 https://github.com/NVIDIA/cuda-samples.git" >> $FILE
    # echo "  RUN chown -R ${MY_UNAME}:${MY_GID} /usr/local/cuda/cuda-samples" >> $FILE
    # echo "  WORKDIR ${CUDA_HOME}/cuda-samples" >> $FILE
    # echo "  RUN make TARGET_ARCH=x86_64 SMS='89'" >> $FILE

    echo "  USER $MY_UNAME" >> $FILE
    echo "  COPY docker.bashrc /home/${MY_UNAME}/.bashrc" >> $FILE 
    
   # START: install any additional package required for your image here
    # echo "  COPY requirements.txt /home/${MY_UNAME}/requirements.txt" >> $FILE
    # echo "  RUN pip install -r /home/${MY_UNAME}/requirements.txt" >> $FILE
    
    # Install flashinfer-bench dependencies
    echo "  RUN pip install --no-cache-dir pydantic>=2.0.0 safetensors>=0.5.0" >> $FILE
    echo "  RUN pip install --no-cache-dir flashinfer-python>=0.3.1" >> $FILE
    echo "  RUN pip install --no-cache-dir apache-tvm-ffi>=0.1.2" >> $FILE
    echo "  RUN pip install --no-cache-dir triton" >> $FILE
    
    # Install flashinfer-bench in editable mode (mounted volume, so just install deps)
    # The actual package will be installed from the mounted directory at runtime
    # END: install any additional package required for your image here
    echo "  RUN . /home/${MY_UNAME}/.bashrc" >> $FILE
    echo "  WORKDIR $DIR/.." >> $FILE
    # Note: pip install -e is done at runtime since project dir is mounted, not copied
    # The CMD:
    # 1) Starts D-Bus daemon for keyring support
    # 2) Starts gnome-keyring-daemon with auto-unlock
    # 3) Only copies claude config from staging if no credentials exist (preserves saved auth)
    # 4) Installs package in editable mode
    # 5) Starts bash
    cat >> $FILE << 'DOCKERFILE_CMD'
  CMD ["/bin/bash", "-c", "eval $(dbus-launch --sh-syntax) && echo '' | gnome-keyring-daemon --unlock --components=secrets 2>/dev/null; export $(gnome-keyring-daemon --start --components=secrets 2>/dev/null); if [ -d /tmp/host-claude-config ] && [ ! -f ~/.claude/.credentials.json ]; then mkdir -p ~/.claude && cp -r /tmp/host-claude-config/* ~/.claude/ 2>/dev/null || true && echo 'Copied Claude config to container'; fi; pip install -e . --quiet; exec /bin/bash"]
DOCKERFILE_CMD

    docker buildx build -f dev.dockerfile -t ${IMAGE} .
fi

EXTRA_MOUNTS=""
# HF_HOME=${HF_HOME:-/.cache/huggingface}
# if [ -d "/home/${MY_UNAME}/.cache/" ]; then
#     EXTRA_MOUNTS+=" --mount type=bind,source=/home/${MY_UNAME}/scratch,target=/home/${MY_UNAME}/scratch"
# fi
CACHE_FOLDER_ON_HOST=/home/${MY_UNAME}/scratch/.cache/
MOUNT_CACHE_FOLDER=" --mount type=bind,source=${CACHE_FOLDER_ON_HOST},target=/home/${MY_UNAME}/.cache"

CODE_FOLDER=/home/${MY_UNAME}/code/github/clones/flashinfer-trace
MOUNT_CODE_FOLDER="--mount type=bind,source=${CODE_FOLDER},target=${CODE_FOLDER}"

DATA_FOLDER=/home/${MY_UNAME}/data
MOUNT_DATA_FOLDER=" --mount type=bind,source=${DATA_FOLDER},target=${DATA_FOLDER}"

# Copy Claude config into container (read-only mount to staging, then copy at startup)
# This ensures container changes don't affect the host's ~/.claude
CLAUDE_CONFIG_FOLDER=/home/${MY_UNAME}/.claude
CLAUDE_STAGING_PATH=/tmp/host-claude-config
MOUNT_CLAUDE_CONFIG=""
if [ -d "${CLAUDE_CONFIG_FOLDER}" ]; then
    MOUNT_CLAUDE_CONFIG=" --mount type=bind,source=${CLAUDE_CONFIG_FOLDER},target=${CLAUDE_STAGING_PATH},readonly"
fi

# Claude Code authentication: pass ANTHROPIC_API_KEY if set on host
# Get API key from: https://console.anthropic.com/settings/keys
# Export it on host: export ANTHROPIC_API_KEY=sk-ant-...
CLAUDE_ENV_VARS=""
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    CLAUDE_ENV_VARS="-e ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY}"
fi

# Parse WITH_OLLAMA argument (default: true)
WITH_OLLAMA=false
if [[ "$1" == "WITH_OLLAMA="* ]]; then
    WITH_OLLAMA="${1#WITH_OLLAMA=}"
    shift
fi

# Only run Ollama setup if WITH_OLLAMA is true
if [[ "$WITH_OLLAMA" == "true" || "$WITH_OLLAMA" == "True" ]]; then
    # Ensure the llmnet network exists
    docker network inspect llmnet >/dev/null 2>&1 || docker network create llmnet

    MODEL_NAME=qwen3:8b
    docker run -d --rm --gpus all --name ollama --network llmnet -p 11434:11434 ollama/ollama

    # Wait until Ollama API is ready
    until curl -s http://localhost:11434 | grep -q 'Ollama'; do
        echo "Waiting for Ollama to be ready..."
        sleep 1
    done

    docker exec -it ollama ollama pull ${MODEL_NAME}
fi

# If WITH_OLLAMA is true, use --network llmnet, else use default network
NETWORK_ARG=""
if [[ "$WITH_OLLAMA" == "true" || "$WITH_OLLAMA" == "True" ]]; then
    NETWORK_ARG="--network llmnet"
fi

docker run \
    --gpus \"device=all\" \
    $NETWORK_ARG \
    --ipc=host --ulimit memlock=-1 --ulimit stack=67108864 -it --rm \
    --mount type=bind,source=${DIR}/..,target=${DIR}/.. \
    ${MOUNT_CODE_FOLDER} \
    ${MOUNT_CLAUDE_CONFIG} \
    ${CLAUDE_ENV_VARS} \
    --shm-size=8g \
    ${IMAGE}

# -v /var/run/docker.sock:/var/run/docker.sock \
# ${MOUNT_CODE_FOLDER} \
# ${MOUNT_DATA_FOLDER} \
# --name dlr  \
# -p 8888:8888 -p 6006:6006 \
# --mount type=bind,source=${DIR}/..,target=${DIR}/.. \
# ${MOUNT_CACHE_FOLDER} \
# ${MOUNT_DATA_FOLDER} \
 
cd -


