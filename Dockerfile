FROM ubuntu:24.04
ARG NEOVIM_RELEASE=https://github.com/neovim/neovim/releases/download/v0.13.0/nvim-linux-x86_64.tar.gz

RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/*
RUN mkdir /neovim && curl -fsSL "$NEOVIM_RELEASE" -o /tmp/neovim.tar.gz \
    && tar xzf /tmp/neovim.tar.gz --strip-components=1 -C /neovim \
    && rm /tmp/neovim.tar.gz
RUN git clone --depth 1 https://github.com/nvim-mini/mini.doc.git /mini.doc

# Mount the plugin checkout here to regenerate its Vim help.
WORKDIR /app
ENTRYPOINT ["/neovim/bin/nvim", "--headless", "-u", "NONE", "-i", "NONE", "--cmd", "set rtp+=. rtp+=/mini.doc", "-l", "scripts/gendocs.lua"]
