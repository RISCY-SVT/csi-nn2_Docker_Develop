# syntax=docker/dockerfile:1.7  # BuildKit syntax
FROM ubuntu:24.04
LABEL maintainer="Sergey Tyurin <@Custler>"
###############################################################################
# Version: 1.2.0
# Date:    2025-10-15
# Author:  Sergey Tyurin
# License: MIT
###############################################################################

########################################################################
# ---------- 1. build-time arguments ----------------------------------
########################################################################
ARG USER_ID=1000
ARG GROUP_ID=1000
ARG USER_NAME=ubuntu
ARG CONTAINER_NAME
ARG NVM_VERSION
ARG NODEJS_VERSION
ARG HHB_VERSION
ARG SHL_PYTHON_VERSION

RUN set -eux; \
  if [ -z "${USER_NAME}" ]; then \
    echo "ERROR: USER_NAME must not be empty" >&2; \
    exit 1; \
  fi; \
  desired_home="/home/${USER_NAME}"; \
  # Rename the stock ubuntu account only when it shares the target UID.
  if getent passwd ubuntu >/dev/null; then \
    if [ "$(id -u ubuntu)" -eq "${USER_ID}" ] && [ "${USER_NAME}" != "ubuntu" ]; then \
      usermod -l "${USER_NAME}" -d "${desired_home}" -m ubuntu; \
    fi; \
  fi; \
  # If the desired UID is already taken, rename that account instead of creating a duplicate.
  if getent passwd "${USER_ID}" >/dev/null; then \
    current_name="$(getent passwd "${USER_ID}" | cut -d: -f1)"; \
    if [ "${current_name}" != "${USER_NAME}" ]; then \
      usermod -l "${USER_NAME}" -d "${desired_home}" -m "${current_name}"; \
    fi; \
  fi; \
  # Ensure the primary group with the desired GID exists without renaming unrelated groups.
  if getent group "${USER_NAME}" >/dev/null; then \
    if [ "$(getent group "${USER_NAME}" | cut -d: -f3)" -ne "${GROUP_ID}" ]; then \
      groupmod -g "${GROUP_ID}" "${USER_NAME}"; \
    fi; \
  elif ! getent group "${GROUP_ID}" >/dev/null; then \
    groupadd -g "${GROUP_ID}" "${USER_NAME}"; \
  fi; \
  # Create or update the user so that UID, GID, shell, and home align with the host account.
  if id -u "${USER_NAME}" >/dev/null 2>&1; then \
    usermod -u "${USER_ID}" -g "${GROUP_ID}" -d "${desired_home}" -s /bin/bash "${USER_NAME}"; \
  else \
    useradd -m -u "${USER_ID}" -g "${GROUP_ID}" -s /bin/bash "${USER_NAME}"; \
  fi; \
  mkdir -p "${desired_home}"; \
  chown -R "${USER_ID}:${GROUP_ID}" "${desired_home}"; \
  if [ "${USER_NAME}" != "ubuntu" ] && [ -d /home/ubuntu ]; then \
    rm -rf /home/ubuntu; \
  fi

########################################################################
# ---------- 2. base OS preparation -----------------------------------
########################################################################
ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=Europe/Madrid

# Do not install recommended/suggested packages
RUN echo 'APT::Get::Assume-Yes "true";' > /etc/apt/apt.conf.d/00-docker
# RUN echo 'APT::Get::Install-Suggests "0";' >> /etc/apt/apt.conf.d/00-docker
# RUN echo 'APT::Get::Install-Recommends "0";' >> /etc/apt/apt.conf.d/00-docker
# RUN echo 'APT::Install-Suggests "0";' >> /etc/apt/apt.conf.d/00-docker
# RUN echo 'APT::Install-Recommends "0";' >> /etc/apt/apt.conf.d/00-docker

# Base packages
RUN apt update && apt upgrade && apt install -y --no-install-recommends \
    aptitude bc bison build-essential cmake cpio curl file flex git gh gpg jq less \
    ripgrep fd-find universal-ctags \
    dosfstools mtools libedit-dev libjpeg-dev libgl1 libglib2.0-0 libsm6 libxext6 \
    libncurses5-dev libxml2-dev libz-dev libzstd-dev libssl-dev \
    locales lsb-release mc ninja-build openssh-client p7zip-full software-properties-common \
    pkg-config python3 python3-dev python3-pip python3-setuptools python-is-python3 \
    rsync sudo tree vim wget zlib1g-dev unzip u-boot-tools zip qemu-user qemu-user-static gdb-multiarch \
    gcc-14-riscv64-linux-gnu g++-14-riscv64-linux-gnu binutils-riscv64-linux-gnu \
    clang-20 lld-20 ninja-build \
    && apt clean 

# Locales
RUN locale-gen en_US.UTF-8 ru_RU.UTF-8 && \
    update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    LANGUAGE=en_US:en

# python -> python3 symlink
RUN ln -sf /usr/bin/python3 /usr/bin/python

########################################################################
# ---------- 3. user & sudo -------------------------------------------
########################################################################
RUN set -eux; \
    usermod -aG sudo ${USER_NAME} || true; \
    mkdir -p /data; \
    chown -R ${USER_ID}:${GROUP_ID} /data; \
    echo "${USER_NAME} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/${USER_NAME}; \
    chmod 0440 /etc/sudoers.d/${USER_NAME}

########################################################################
# ---------- 4. Python dependencies -----------------------------------
########################################################################
# --- Add Python 3.10 alongside system Python 3.12 ---
RUN add-apt-repository -y ppa:deadsnakes/ppa \
 && apt-get update && apt-get install -y --no-install-recommends \
      python3.10 python3.10-dev python3.10-venv \
 && python3.10 -m ensurepip --upgrade 
# Sources: deadsnakes PPA and using ensurepip to bootstrap pip for a specific Python.
# https://launchpad.net/~deadsnakes/+archive/ubuntu/ppa
# https://ubuntuhandbook.org/index.php/2024/02/install-python-3-13-ubuntu/  (ensurepip usage)

# ENV PIP_BREAK_SYSTEM_PACKAGES=1 PIP_ROOT_USER_ACTION=ignore
ENV PIP_CONFIG_FILE=/dev/null \
    PIP_INDEX_URL=https://download.pytorch.org/whl/cpu \
    PIP_EXTRA_INDEX_URL=https://pypi.org/simple

RUN python3.10 -m pip install --no-cache-dir \
        numpy cython gradio gradio_imageslider \
        hhb==${HHB_VERSION} hhb-tvm==${HHB_VERSION} \
        matplotlib ml_dtypes onnx onnxruntime onnxscript \
        onnx-simplifier onnxslim packaging psutil scipy pyyaml \
        shl-python==${SHL_PYTHON_VERSION} sympy  \
        typer typing_extensions

########################################################################
# ---------- 5. Install openAI codex and Cloude code -------------------
########################################################################
RUN curl -fsSL https://deb.nodesource.com/setup_${NODEJS_VERSION}.x | bash - \
 && apt-get update && apt-get install -y --no-install-recommends nodejs \
 && npm config set fund false && npm config set audit false \
 && npm i -g @openai/codex @anthropic-ai/claude-code \
 && rm -rf /var/lib/apt/lists/*
# Docs: NodeSource install; Codex & Claude Code npm packages.
# https://deb.nodesource.com/ ; https://www.npmjs.com/package/@openai/codex ; https://www.npmjs.com/package/@anthropic-ai/claude-code

########################################################################
# ---------- 6. Install Xuantie and SpacemiT RISC-V toolchains ---------
########################################################################
ENV TOOLROOT=/opt/riscv \
    RISCV_CFLAGS="-march=rv64gcv_zvfh -mabi=lp64d -O3"
# ENV RISCV_CFLAGS="-march=rv64gcv0p7_zfh_xtheadc -mabi=lp64d -O3"

ENV ZSTD_LIB_DIR=/usr/lib/x86_64-linux-gnu

# Download and install RISC-V Xuantie toolchain
# The toolchain is downloaded from the official Aliyun OSS repository.
# The version can be changed to the latest one available at the time of building the image.
# Available versions can be found at https://www.xrvm.cn/community/download?id=4460156621967921152

# Install Xuantie RISC-V toolchain  
RUN mkdir -p /tmp/toolchain /opt/Xuantie && \
    cd /tmp/toolchain && \
    wget -q https://occ-oss-prod.oss-cn-hangzhou.aliyuncs.com/resource//1755679709552/Xuantie-900-gcc-linux-6.6.0-glibc-x86_64-V3.2.0-20250627.tar.gz && \
    wget -q https://occ-oss-prod.oss-cn-hangzhou.aliyuncs.com/resource//1756172541396/Xuantie-900-llvm-linux-6.6.0-glibc-x86_64-V2.2.1-20250701.tar.gz && \
    tar -xzf *gcc*.tar.gz  -C /opt/Xuantie --strip-components=1 && \
    tar -xzf *llvm*.tar.gz -C /opt/Xuantie --strip-components=1

# Install SpacemiT RISC-V toolchain
RUN mkdir -p /opt/SpacemiT && \
    cd /tmp/toolchain && \
    wget -q http://archive.spacemit.com/toolchain/spacemit-toolchain-linux-glibc-x86_64-v1.1.2.tar.xz && \
    tar -xJf *toolchain*.tar.xz -C /opt/SpacemiT --strip-components=1 && \
    rm -rf /tmp/toolchain

########################################################################
# ---------- 7. Canonical PATH and switcher for toolchains -------------
########################################################################
# We expose a stable symlink /opt/riscv -> { /opt/SpacemiT | /opt/Xuantie }
RUN ln -sfn /opt/SpacemiT /opt/riscv
ENV TOOLROOT=/opt/riscv
ENV RISCV_TOOLCHAIN_ROOT=/opt/riscv
# Small helper to switch default toolchain: select-riscv-toolchain spacemit|xuantie
RUN printf '%s\n' \
'#!/usr/bin/env bash' \
'set -euo pipefail' \
'case "${1:-}" in' \
'  sp|spacemit) target="/opt/SpacemiT";;' \
'  xt|xuantie)  target="/opt/Xuantie";;' \
'  *) echo "Usage: select-riscv-toolchain [spacemit|xuantie]"; exit 1;;' \
'esac' \
'if [ ! -d "$target" ]; then echo "Error: $target not found"; exit 2; fi' \
'ln -sfn "$target" /opt/riscv' \
'echo "Switched /opt/riscv -> $target"' \
> /usr/local/bin/select-riscv-toolchain && chmod +x /usr/local/bin/select-riscv-toolchain \
 && chown ${USER_ID}:${GROUP_ID} /usr/local/bin/select-riscv-toolchain 

# ---------- глобальное окружение для всех процессов ------------------
ENV PATH="/opt/riscv/bin:${PATH}" \
    CC="/opt/riscv/bin/riscv64-unknown-linux-gnu-gcc" \
    CXX="/opt/riscv/bin/riscv64-unknown-linux-gnu-g++" \
    CROSS_PREFIX="/opt/riscv/bin/riscv64-unknown-linux-gnu" \
    DIRECT_BUILD=1 

########################################################################
# ---------- 8. hhb wrapper -------------------------------------------
########################################################################
RUN tee /usr/local/bin/hhb >/dev/null <<'PY'
#!/usr/bin/python3
# -*- coding: utf-8 -*-
import re, sys
from hhb.main import main
if __name__ == '__main__':
    sys.argv[0] = re.sub(r'(-script\.pyw|\.exe)?$', '', sys.argv[0])
    sys.exit(main())
PY
RUN chmod +x /usr/local/bin/hhb

########################################################################
# ---------- 9. shell tweaks for the user -----------------------------
########################################################################
# ~/.bashrc: aliases & helper functions only
RUN mkdir -p /home/${USER_NAME} && \
    tee -a /home/${USER_NAME}/.bashrc >/dev/null <<'BASH'
# aliases
alias la='ls -A'
alias l='ls -CF'
alias ll='ls -alhFp'
alias hcg='cat ~/.bash_history | grep '
alias 7zip='7za a -t7z -m0=lzma2:d1536m:fb273:mf=bt4:lc4:pb2 -mx=9 -myx=9 -ms=4g -mqs=on -mmt=8 '
alias cls='clear;clear'
alias gcrs='git clone --recurse-submodules '
alias gprs='git pull  --recurse-submodules '

# coloured prompt
export PS1="\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ "

# helper: print PATH line by line
path() {
    local IFS=:
    printf '%s\n' ${PATH}
}

# helper: print LD_LIBRARY_PATH
libs() {
    local IFS=:
    printf '%s\n' ${LD_LIBRARY_PATH}
}
BASH

# ~/.bash_profile: source .bashrc for login shells
RUN tee /home/${USER_NAME}/.bash_profile >/dev/null <<'BASH'
# Load user aliases and functions
[ -f ~/.bashrc ] && . ~/.bashrc
BASH

RUN chown -R ${USER_ID}:${GROUP_ID} /home/${USER_NAME} /opt

# ---- Developer-friendly greeting ----
RUN printf '%s\n' \
'#!/usr/bin/env bash' \
'echo "[dev] glibc: $(ldd --version | head -1)"' \
'echo "[dev] node : $(command -v node)  $(node -v) | npm: $(npm -v)"' \
'echo "[dev] codex: $(command -v codex || echo not-installed)"' \
'echo "[dev] claude: $(command -v claude || echo not-installed)"' \
'echo "[dev] riscv default: ${RISCV_TOOLCHAIN_ROOT} -> $(readlink -f ${RISCV_TOOLCHAIN_ROOT} || echo missing)"' \
> /etc/profile.d/dev-banner.sh && chmod +x /etc/profile.d/dev-banner.sh


########################################################################
# ---------- 10. working dir & entrypoint ------------------------------
########################################################################
WORKDIR /data
USER ${USER_NAME}
SHELL ["/bin/bash", "-lc"]
CMD ["/bin/bash"]
