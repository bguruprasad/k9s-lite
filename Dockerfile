# Extended image: the real k9s, the unmodified k9l script, and the CLIs that
# both can drive.
#
#   docker build -t k9l .
#   docker run -it --rm -v ~/.kube:/kube:ro k9l        # k9s
#   docker run -it --rm -v ~/.kube:/kube:ro k9l k9l    # the script
#
# The script itself is not forked or patched for the image; anything specific
# to running in a container lives in docker/entrypoint.sh.

# --- tools: runs on the build machine's CPU, downloads for the target CPU ---
FROM --platform=$BUILDPLATFORM debian:trixie-slim AS tools
ARG TARGETARCH
ARG K9S_VERSION=v0.60.0
ARG KUBECTL_VERSION=v1.38.0
ARG OC_VERSION=4.22.7
ARG ARGOCD_VERSION=v3.6.7
ARG HELM_VERSION=v4.3.3
ARG STERN_VERSION=1.35.0
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /dl
RUN mkdir /out

# Every download is checked against the checksum its publisher ships with it.
RUN base=https://github.com/derailed/k9s/releases/download/$K9S_VERSION; \
    f=k9s_Linux_$TARGETARCH.tar.gz; \
    curl -fsSLO "$base/$f"; \
    curl -fsSL "$base/checksums.sha256" | grep " $f\$" | sha256sum -c -; \
    tar -xzf "$f" k9s; \
    install -m 755 k9s /out/k9s

RUN base=https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$TARGETARCH; \
    curl -fsSLO "$base/kubectl"; \
    echo "$(curl -fsSL "$base/kubectl.sha256")  kubectl" | sha256sum -c -; \
    install -m 755 kubectl /out/kubectl

RUN base=https://mirror.openshift.com/pub/openshift-v4/clients/ocp/$OC_VERSION; \
    case "$TARGETARCH" in amd64) arch="" ;; *) arch="-$TARGETARCH" ;; esac; \
    f=openshift-client-linux$arch-$OC_VERSION.tar.gz; \
    curl -fsSLO "$base/$f"; \
    curl -fsSL "$base/sha256sum.txt" | grep " $f\$" | sha256sum -c -; \
    tar -xzf "$f" oc; \
    install -m 755 oc /out/oc

RUN base=https://github.com/argoproj/argo-cd/releases/download/$ARGOCD_VERSION; \
    f=argocd-linux-$TARGETARCH; \
    curl -fsSLO "$base/$f"; \
    curl -fsSL "$base/cli_checksums.txt" | grep " $f\$" | sha256sum -c -; \
    install -m 755 "$f" /out/argocd

RUN f=helm-$HELM_VERSION-linux-$TARGETARCH.tar.gz; \
    curl -fsSLO "https://get.helm.sh/$f"; \
    curl -fsSL "https://get.helm.sh/$f.sha256sum" | sha256sum -c -; \
    tar -xzf "$f" "linux-$TARGETARCH/helm"; \
    install -m 755 "linux-$TARGETARCH/helm" /out/helm

RUN base=https://github.com/stern/stern/releases/download/v$STERN_VERSION; \
    f=stern_${STERN_VERSION}_linux_$TARGETARCH.tar.gz; \
    curl -fsSLO "$base/$f"; \
    curl -fsSL "$base/checksums.txt" | grep " $f\$" | sha256sum -c -; \
    tar -xzf "$f" stern; \
    install -m 755 stern /out/stern

# --- script: the same single-file build a release ships ---
FROM --platform=$BUILDPLATFORM debian:trixie-slim AS script
WORKDIR /src
COPY . .
RUN bash hack/build-dist.sh

# --- final image ---
FROM debian:trixie-slim
# less: pager views; vim-tiny: `e` (edit); libgssapi: needed by oc
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates less libgssapi-krb5-2 vim-tiny \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -m 1777 /home/k9l
COPY --from=tools /out/ /usr/local/bin/
COPY --from=script /src/dist/k9s-lite.dist.sh /usr/local/bin/k9l
COPY docker/entrypoint.sh /usr/local/bin/k9l-entrypoint
# The name to pull, shown in the entrypoint's messages
ARG K9L_IMAGE=ghcr.io/bguruprasad/k9l
# HOME is world-writable so `--user` works with any uid. The image is updated
# by pulling, so the script's own update check is off.
ENV HOME=/home/k9l \
    LANG=C.UTF-8 \
    EDITOR=vi \
    KUBE_EDITOR=vi \
    K9L_NO_UPDATE_CHECK=1 \
    K9L_IMAGE=$K9L_IMAGE
WORKDIR /home/k9l
LABEL org.opencontainers.image.source=https://github.com/bguruprasad/k9s-lite \
      org.opencontainers.image.description="k9s and k9s-lite (k9l) with kubectl, oc, argocd, helm and stern" \
      org.opencontainers.image.licenses=MIT
ENTRYPOINT ["k9l-entrypoint"]
