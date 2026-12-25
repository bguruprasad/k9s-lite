#!/usr/bin/env bash
# Container entrypoint: point kubectl/oc at the mounted kubeconfig without ever
# needing to write to it, then hand over to the unmodified k9l script.
set -u

K9L_IMAGE=${K9L_IMAGE:-ghcr.io/bguruprasad/k9l}
KUBE_SRC=${KUBECONFIG:-/kube/config}

for arg in "$@"; do
  case "$arg" in
    --update)
      echo "This is the container image - update it by pulling a newer one:" >&2
      echo "  docker pull $K9L_IMAGE" >&2
      exit 1 ;;
    -h|--help|-V|--version) exec k9l "$@" ;;   # no cluster needed
  esac
done

if [[ -z ${K9L_DEMO:-} ]]; then
  if [[ -z ${KUBECONFIG:-} && ! -r $KUBE_SRC ]]; then
    echo "No readable kubeconfig at $KUBE_SRC. Mount your .kube directory:" >&2
    echo "  docker run -it --rm -v ~/.kube:/kube:ro $K9L_IMAGE" >&2
    exit 1
  fi
  # Context switches (`c`) must work although the mount is read-only.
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

exec k9l "$@"
