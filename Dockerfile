# Build with an empty context using docker build -t dapui-docs - < Dockerfile
FROM ubuntu:24.04 AS tools
ADD --checksum=sha256:c5729f72f4e1928b5a986237f6b9e0751471724734389c3d6110dab857a805a0 \
    https://github.com/neovim/neovim/releases/download/v0.13.0/nvim-linux-x86_64.tar.gz /tmp/nvim.tar.gz
ADD --checksum=sha256:06cc0d960ddb2d720aa5252a571de1a013cf247e5a7fd5a0e44aea8e68ba8e91 \
    https://codeload.github.com/nvim-mini/mini.doc/tar.gz/d10fb72818860bced5228a736a3ece62f90fae56 /tmp/doc.tar.gz
RUN mkdir /neovim /mini.doc \
    && tar xzf /tmp/nvim.tar.gz --strip-components=1 -C /neovim \
    && tar xzf /tmp/doc.tar.gz --strip-components=1 -C /mini.doc

FROM ubuntu:24.04
COPY --from=tools /neovim /neovim
COPY --from=tools /mini.doc /mini.doc
WORKDIR /app
ENV NVIM=/neovim/bin/nvim DAPUI_TEST_DEPS=/
ENTRYPOINT ["./scripts/docgen"]
