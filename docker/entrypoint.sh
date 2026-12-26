#!/usr/bin/env bash
# Container entrypoint: point kubectl/oc at the mounted kubeconfig without ever
# needing to write to it, then start k9s, or the k9l script when the first
# argument is `k9l`. All other arguments are passed on unchanged.
set -u

K9L_IMAGE=${K9L_IMAGE:-ghcr.io/bguruprasad/k9l}
KUBE_SRC=${KUBECONFIG:-/kube/config}

TOOL=k9s
case "${1:-}" in
  k9s|k9l) TOOL=$1; shift ;;
esac

needs_cluster=1
[[ $TOOL == k9l && -n ${K9L_DEMO:-} ]] && needs_cluster=""
case "$TOOL ${1:-}" in
  "k9s version"|"k9s info"|"k9s help") needs_cluster="" ;;
esac
for arg in "$@"; do
  case "$TOOL $arg" in
    "k9l --update")
      echo "This is the container image - update it by pulling a newer one:" >&2
      echo "  docker pull $K9L_IMAGE" >&2
      exit 1 ;;
    "k9l -V"|"k9l --version"|*" -h"|*" --help")
      needs_cluster="" ;;
  esac
done

if [[ -n $needs_cluster ]]; then
  if [[ -z ${KUBECONFIG:-} && ! -r $KUBE_SRC ]]; then
    echo "No readable kubeconfig at $KUBE_SRC. Mount your .kube directory:" >&2
    echo "  docker run -it --rm -v ~/.kube:/kube:ro $K9L_IMAGE" >&2
    exit 1
  fi
  # Context switches must work although the mount is read-only.
  # - kubectl merges the files in KUBECONFIG and saves current-context to the
  #   first one, so an empty private file goes in front.
  # - It also creates a .lock next to every file, so the real ones are reached
  #   through symlinks in a writable directory. The whole directory is linked
  #   to keep relative certificate paths working.
  # Links rather than a copy: an `oc login` on the host is then picked up on
  # the next refresh.
  state=$(mktemp -d) || exit 1
  printf 'apiVersion: v1\nkind: Config\n' > "$state/context"
  merged=$state/context
  n=0
  IFS=: read -ra files <<< "$KUBE_SRC"
  for f in "${files[@]}"; do
    [[ -n $f ]] || continue
    n=$((n + 1))
    mkdir "$state/$n"
    ln -s "$(cd "$(dirname "$f")" && pwd)"/* "$state/$n/"
    merged+=:$state/$n/${f##*/}
  done
  export KUBECONFIG=$merged
fi

exec "$TOOL" "$@"
