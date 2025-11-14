# CSI-NN2 Docker Develop

Containerized RISC-V development environment that mirrors the toolchain stack used for CSI-NN2 and SHL workflows. The image is built from Ubuntu 24.04 and layers the Xuantie and SpacemiT cross-compilers, Python 3.10 (with HHB, SHL, ONNX tooling), Node.js (with OpenAI Codex & Claude Code CLIs), and a tuned Bash shell so you can build, debug, and profile CSI projects identically across hosts.

## What You Get
- **Deterministic user mapping** – build args let the container user match your host UID/GID, so files created under `./data` stay editable from the host.
- **Dual RISC-V toolchains** – Xuantie GCC/LLVM and SpacemiT toolchains are installed side by side with a `select-riscv-toolchain` helper that flips `/opt/riscv`.
- **Complete ML/HW tool stack** – Python 3.10 (alongside the system Python 3.12) with HHB, SHL, ONNX Runtime, Gradio, SciPy, etc., plus QEMU, clang-20, and gdb-multiarch.
- **AI coding assistants** – Node.js installs `@openai/codex` and `@anthropic-ai/claude-code` globally for quick CLI usage.
- **Developer niceties** – ripgrep/fd/ctags, colored prompt, handy aliases, and a greeting banner that shows active toolchain & runtimes whenever you attach to the container.

## Repository Layout
| Path | Description |
| --- | --- |
| `Dockerfile` | Builds the Ubuntu 24.04 development image with all toolchains and language runtimes. |
| `docker-compose.yml` | Runs one long-lived dev container named via `CONTAINER_NAME`; mounts `./data` to `/data`. |
| `build-docker.sh` | Smart wrapper around `docker compose build` / `docker buildx bake` with caching, multi-arch, and version refresh helpers. |
| `run-docker.sh` | Ensures the container is up (using Compose) and opens an interactive Bash session inside it. |
| `rsync_csi_to_M.sh` | Convenience script to mirror the repo into `/mnt/hgfs/M/RISCY/<repo>` (useful when running inside VMware/VirtualBox shared folders). |
| `data/` | Workspace directory (created automatically) that is bind-mounted into the container at `/data`. Add your CSI-NN2 sources here. |

## Prerequisites
- Docker Engine 24+ with BuildKit enabled
- Docker Compose v2 (the scripts fall back to `docker-compose` v1 if needed)
- `docker buildx` plugin for multi-arch builds and cache rotation
- `jq` and `curl` if you plan to use `--refresh-versions`

## Configuration (`.env`)
All scripts expect an `.env` file at the repository root. `build-docker.sh` will create and update it with your UID/GID automatically, but you must provide the remaining knobs:

```ini
# identity (auto-filled by build-docker.sh)
USER_ID=1000
GROUP_ID=1000
USER_NAME=svt

# container metadata
CONTAINER_NAME=csi-nn2-dev

# tool versions passed to the Dockerfile
NVM_VERSION=0.40.3      # used by nodesource setup script
NODEJS_VERSION=22       # install Node.js LTS/LTS-next
HHB_VERSION=3.2.3       # hhb & hhb-tvm pip packages
SHL_PYTHON_VERSION=3.2.2
```

Tips:
- Run `./build-docker.sh --refresh-versions` to fetch the latest recommended NVM/Node combo (mode defaults to `lts`; pass `--refresh-versions=current` for bleeding edge).
- Keep `CONTAINER_NAME` unique so Compose creates an isolated bridge network `${CONTAINER_NAME}_net`.

## Build the Image
```bash
# optional: update Node version info inside .env
./build-docker.sh --refresh-versions

# standard build (cached)
./build-docker.sh

# build for multiple platforms and push to registry
./build-docker.sh --platform linux/amd64,linux/arm64 --push
```

Key flags:
- `-s, --service app` builds selected services if you extend the stack.
- `--cache-dir .cache/buildx` overrides the default `.buildx-cache`.
- `--clean-cache` prunes stale BuildKit layers before building.

## Run and Attach
1. Ensure `.env` exists and contains `CONTAINER_NAME`.
2. Launch or reuse the Compose stack and connect:
   ```bash
   ./run-docker.sh
   ```
   The script starts the container if necessary and finally executes `docker exec -ti <name> /bin/bash`.
3. Your code lives under `./data` on the host and `/data` inside the container. The user inside the container matches your host UID/GID, so Git operations remain seamless.

Stop the environment with the Compose command printed by the build script, e.g.:
```bash
docker compose down
```

## Working Inside the Container
- Switch between toolchains with `select-riscv-toolchain spacemit` or `select-riscv-toolchain xuantie`. The helper rewires `/opt/riscv` and updates `$PATH`.
- The RISC-V cross-compilers expose `CC`, `CXX`, and `CROSS_PREFIX` env vars globally, so most build systems pick them up automatically.
- Python 3.10 lives alongside Ubuntu’s default Python. Use `python3.10 -m venv venv` when you need isolated environments; pip defaults to the PyTorch CPU wheel index plus PyPI.
- The `hhb` wrapper installed at `/usr/local/bin/hhb` lets you invoke the tool without worrying about the underlying entry point path.
- Bash aliases (`ll`, `rg`, `gprs`, etc.) plus helper functions (`path`, `libs`) are preloaded from `.bashrc`.

## Sync Helper (Optional)
`rsync_csi_to_M.sh` mirrors the repository into `/mnt/hgfs/M/RISCY/<repo-name>`. This is handy when you are running Docker inside a VM and need to copy the environment to a shared host path. Adjust the destination before using it on non-VMware setups.

```bash
./rsync_csi_to_M.sh
```

## Troubleshooting & Maintenance
- **Cache bloated?** `./build-docker.sh --clean-cache` prunes BuildKit caches; Compose builds also run `docker builder prune -f` automatically.
- **Changing host user?** Re-run `./build-docker.sh` so `.env` picks up the new UID/GID, then rebuild to recreate the user inside the image.
- **Fresh dependencies?** Pass `--no-cache` to force a clean rebuild or `--pull` to ensure the latest base image.
- **Network conflicts?** The Compose file uses a dedicated bridge `${CONTAINER_NAME}_net`. Delete it with `docker network rm <name>` if stale networks remain after `docker compose down`.

## License
Released under the [MIT License](LICENSE).
