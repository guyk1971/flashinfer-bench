# Environment Scripts

This folder contains Docker scripts for running flashinfer-bench in a containerized environment with GPU support and Claude Code CLI.

## Scripts Overview

| Script | Purpose |
|--------|---------|
| `docker_build_run.sh` | Build the Docker image and run a container (first-time setup) |
| `docker_load_and_run.sh` | Load a pre-saved image and run container (for cluster use) |
| `docker_run.sh` | Run container from existing image (simple version) |

## Quick Start

### Local Development

```bash
./docker_build_run.sh
```

This builds the image (if not exists) and runs an interactive container with:
- GPU access
- Project directory mounted
- Claude Code CLI installed
- Editable install of flashinfer-bench

### Cluster Workflow

For cluster environments where you get different nodes but share a home folder:

#### One-Time Setup (on any node)

```bash
# 1. Build and run the base image
./docker_build_run.sh

# 2. In another terminal (while container is running), save the image
./docker_load_and_run.sh save
```

This creates `~/scratch/docker-images/flashinfer-bench-authenticated.tar.gz` (~10-15 GB).

#### On Any Cluster Node

```bash
# Set API key (required for Claude Code - get from https://console.anthropic.com/settings/keys)
export ANTHROPIC_API_KEY=sk-ant-api03-xxxxx...

# Run the container
./docker_load_and_run.sh run
```

The script automatically:
1. Checks if the image is loaded in local docker (instant)
2. If not, loads from the tar file (few minutes, one-time per node)
3. Runs the container with all mounts configured

**Tip:** Add `export ANTHROPIC_API_KEY=...` to your `~/.bashrc` so it's always set.

## Claude Code Authentication

The container includes D-Bus and gnome-keyring support, enabling **both OAuth and API key authentication** methods.

### Method 1: OAuth Authentication (Recommended for personal use)

OAuth authentication is now supported and persisted across container saves:

```bash
# 1. Build and run the container
./docker_build_run.sh

# 2. Inside the container, authenticate Claude Code
claude

# 3. Follow the OAuth flow (opens URL, paste code back)

# 4. In another terminal, save the authenticated image
./docker_load_and_run.sh save

# 5. On any cluster node, run from the saved image
./docker_load_and_run.sh run
```

The OAuth credentials are stored in `~/.claude/.credentials.json` inside the container and are preserved when the image is saved.

### Method 2: Using ANTHROPIC_API_KEY

If you have an API key, you can use it instead of OAuth:

```bash
# Get your API key from: https://console.anthropic.com/settings/keys
export ANTHROPIC_API_KEY=sk-ant-api03-xxxxx...

# Then run the container
./docker_build_run.sh
# or
./docker_load_and_run.sh run
```

**Tip:** Add the export to your `~/.bashrc` for persistence:
```bash
echo 'export ANTHROPIC_API_KEY=sk-ant-api03-xxxxx...' >> ~/.bashrc
```

### How OAuth persistence works

The container is configured with:
- **D-Bus daemon**: Required for gnome-keyring communication
- **gnome-keyring-daemon**: Provides secure credential storage
- **Auto-unlock**: Keyring unlocks automatically on container start

When you run `docker commit`, the OAuth credentials in `~/.claude/.credentials.json` are captured in the image. The keyring daemon is started fresh each time the container runs, but Claude Code uses the persisted credentials file

## Optional: Ollama Integration

To run with a local Ollama LLM server:

```bash
./docker_build_run.sh WITH_OLLAMA=true
# or
./docker_load_and_run.sh run WITH_OLLAMA=true
```

This starts an Ollama container with the `qwen3:8b` model on the `llmnet` Docker network.

## Container Features

- **Base Image**: `nvcr.io/nvidia/pytorch:25.09-py3` (CUDA 13.0)
- **GPU Access**: Full GPU passthrough via `--gpus device=all`
- **Tools Installed**:
  - Claude Code CLI (`claude`)
  - Node.js 22.x
  - Python packages: pydantic, safetensors, flashinfer-python, triton
  - Development tools: nano, gdb, nvidia-cuda-gdb
- **Mounts**:
  - Project directory (editable install)
  - Code folder for flashinfer-trace
  - Cursor server directory (for IDE integration)

## Customization

### Changing the Base Image

Edit `BASE_IMAGE` in `docker_build_run.sh`:

```bash
BASE_IMAGE=nvcr.io/nvidia/pytorch:25.09-py3
```

### Adding Python Dependencies

Add pip install commands in the Dockerfile generation section of `docker_build_run.sh`:

```bash
echo "  RUN pip install --no-cache-dir your-package" >> $FILE
```

### Changing Image Name (for different projects)

Edit `IMAGE_BASE` in `docker_load_and_run.sh` - all other variables derive from it:

```bash
IMAGE_BASE="flashinfer-bench"  # Change this for different projects
# Derived automatically:
# IMAGE_NAME="${IMAGE_BASE}:authenticated"
# IMAGE_TAR_PATH="${IMAGE_TAR_DIR}/${IMAGE_BASE}-authenticated.tar.gz"
```

### Changing Image Save Location

Edit `IMAGE_TAR_DIR` in `docker_load_and_run.sh`:

```bash
IMAGE_TAR_DIR="${HOME}/scratch/docker-images"
```

## Troubleshooting

### Image not found error

```
ERROR: Image tar not found at ~/scratch/docker-images/flashinfer-bench-authenticated.tar.gz
```

Run `./docker_build_run.sh` first, authenticate, then `./docker_load_and_run.sh save`.

### No running container found (when saving)

```
ERROR: No running flashinfer-bench container found
```

Make sure you have a container running from `docker_build_run.sh` before running `save`.

### Rebuilding the image

To force a rebuild (e.g., after changing the Dockerfile):

```bash
docker rmi flashinfer-bench:latest
./docker_build_run.sh
```

### Checking image sizes

```bash
docker images | grep flashinfer
du -h ~/scratch/docker-images/*.tar.gz
```
