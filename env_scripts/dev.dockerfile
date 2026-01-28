FROM nvcr.io/nvidia/pytorch:25.09-py3
  RUN apt-get update
  RUN apt-get -y install nano gdb time
  RUN apt-get -y install nvidia-cuda-gdb
  RUN apt-get -y install sudo
  RUN apt-get -y install dbus dbus-x11 gnome-keyring libsecret-1-0 libsecret-tools
  RUN apt-get -y install curl
  RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  RUN apt-get -y install nodejs
  RUN npm install -g @anthropic-ai/claude-code
  RUN (groupadd -g 30 gkoren || true) && useradd --uid 90013 -g 30 --no-log-init --create-home gkoren && (echo "gkoren:password" | chpasswd) && (echo "gkoren ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers)
  RUN mkdir -p /home/gkoren/code/github/guyk1971/flashinfer-bench/env_scripts
  RUN ln -s code/github/guyk1971/flashinfer-bench/env_scripts/.cursor-server /home/gkoren/.cursor-server
  RUN echo "fs.inotify.max_user_watches=524288" >> /etc/sysctl.conf
  RUN sysctl -p
  USER gkoren
  COPY docker.bashrc /home/gkoren/.bashrc
  RUN pip install --no-cache-dir pydantic>=2.0.0 safetensors>=0.5.0
  RUN pip install --no-cache-dir flashinfer-python>=0.3.1
  RUN pip install --no-cache-dir apache-tvm-ffi>=0.1.2
  RUN pip install --no-cache-dir triton
  RUN . /home/gkoren/.bashrc
  WORKDIR /home/gkoren/code/github/guyk1971/flashinfer-bench/env_scripts/..
  CMD ["/bin/bash", "-c", "eval $(dbus-launch --sh-syntax) && echo '' | gnome-keyring-daemon --unlock --components=secrets 2>/dev/null; export $(gnome-keyring-daemon --start --components=secrets 2>/dev/null); if [ -d /tmp/host-claude-config ] && [ ! -f ~/.claude/.credentials.json ]; then mkdir -p ~/.claude && cp -r /tmp/host-claude-config/* ~/.claude/ 2>/dev/null || true && echo 'Copied Claude config to container'; fi; pip install -e . --quiet; exec /bin/bash"]
