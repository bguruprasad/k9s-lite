# Extended image: the real k9s, the unmodified k9l script and kubectl, on a
# base chosen to carry as few known vulnerabilities as possible.
#
#   docker build -t k9l .
#   docker run -it --rm -v ~/.kube:/kube:ro k9l        # k9s
#   docker run -it --rm -v ~/.kube:/kube:ro k9l k9l    # the script

# --- tools: runs on the build machine's CPU, builds for the target CPU ---
FROM --platform=$BUILDPLATFORM golang:1.27.5 AS tools
ARG TARGETARCH
ARG K9S_VERSION=v0.60.0
ARG KUBECTL_VERSION=v1.38.0
# Newer than the version k9s v0.60.0 asks for: fixes CVE-2026-97044
ARG X_NET_VERSION=v0.64.0
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]
RUN mkdir /out

# kubectl is the official binary, checked against its published checksum.
WORKDIR /dl
RUN base=https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$TARGETARCH; \
    curl -fsSLO "$base/kubectl"; \
    echo "$(curl -fsSL "$base/kubectl.sha256")  kubectl" | sha256sum -c -; \
    install -m 755 kubectl /out/kubectl

# k9s is compiled here from its released source, because the official binary was
# built with an older Go that has known vulnerabilities. Go verifies the source
# against its public checksum database. Once a k9s release scans clean, this
# can go back to a plain download.
RUN src=$(go mod download -json "github.com/derailed/k9s@$K9S_VERSION" \
      | sed -n 's/.*"Dir": "\(.*\)".*/\1/p'); \
    cp -r "$src" /src; chmod -R u+w /src
WORKDIR /src
RUN go get "golang.org/x/net@$X_NET_VERSION"
RUN p=github.com/derailed/k9s/cmd; \
    CGO_ENABLED=0 GOARCH=$TARGETARCH go build -trimpath \
      -ldflags "-s -w -X $p.version=$K9S_VERSION -X $p.skipLatestRevCheck=true" \
      -o /out/k9s .

# --- script: the same single-file build a release ships ---
FROM --platform=$BUILDPLATFORM debian:trixie-slim AS script
WORKDIR /src
COPY . .
RUN bash hack/build-dist.sh

# --- final image ---
# Wolfi: a small glibc distribution whose packages are patched continuously.
# Not pinned on purpose, so that every rebuild picks up the latest fixes.
FROM chainguard/wolfi-base:latest
RUN apk add --no-cache -X https://packages.wolfi.dev/os bash less \
 && mkdir -m 1777 /home/k9l
COPY --from=tools /out/ /usr/local/bin/
COPY --from=script /src/dist/k9s-lite.dist.sh /usr/local/bin/k9l
COPY docker/entrypoint.sh /usr/local/bin/k9l-entrypoint
# The name to pull, shown in the entrypoint's messages
ARG K9L_IMAGE=ghcr.io/bguruprasad/k9l
# HOME is world-writable so `--user` works with any uid. The image is updated
# by pulling, so the script's own update check is off.
ENV HOME=/home/k9l \
    PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin \
    LANG=C.UTF-8 \
    EDITOR=vi \
    KUBE_EDITOR=vi \
    K9L_NO_UPDATE_CHECK=1 \
    K9L_IMAGE=$K9L_IMAGE
WORKDIR /home/k9l
LABEL org.opencontainers.image.source=https://github.com/bguruprasad/k9s-lite \
      org.opencontainers.image.description="k9s and k9s-lite (k9l) with kubectl" \
      org.opencontainers.image.licenses=MIT
ENTRYPOINT ["k9l-entrypoint"]
