#!/usr/bin/env bash
# Smoke test for the container image: the bundled tools run, the TUI passes the
# same pty assertions as the script, and a read-only kubeconfig works.
#
# Usage: hack/smoke-image.sh <image>
set -u
cd "$(dirname "$0")/.." || exit 1

IMAGE=${1:?usage: hack/smoke-image.sh <image>}
fail=0
ok()  { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

for c in "k9s version" "kubectl version --client"; do
  # shellcheck disable=SC2086  # split into command and arguments on purpose
  if out=$(docker run --rm --entrypoint "" "$IMAGE" $c 2>&1); then
    ok "$c"
  else
    bad "$c (got: $out)"
  fi
done

want="k9s-lite v$(sed -n 's/^K9L_VERSION="\(.*\)"/\1/p' k9s-lite.sh)"
out=$(docker run --rm "$IMAGE" k9l --version 2>&1)
if [[ $out == "$want" ]]; then ok "k9l --version"; else bad "k9l --version (got: $out)"; fi

if out=$(docker run --rm "$IMAGE" k9l --update 2>&1); then
  bad "--update should refuse inside the image"
elif [[ $out == *"docker pull"* ]]; then
  ok "--update points at docker pull"
else
  bad "--update (got: $out)"
fi

if out=$(docker run --rm "$IMAGE" 2>&1); then
  bad "missing kubeconfig should be an error"
elif [[ $out == *"No readable kubeconfig"* ]]; then
  ok "missing kubeconfig explains the mount"
else
  bad "missing kubeconfig (got: $out)"
fi

# Read-only mount: switching context must work and leave the file untouched.
# k9s is swapped for a probe so the real entrypoint sets up the environment.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
chmod 755 "$tmp"
cat > "$tmp/config" <<'EOF'
apiVersion: v1
kind: Config
current-context: one
clusters: [{name: c, cluster: {server: "https://127.0.0.1:1"}}]
users: [{name: u, user: {token: t}}]
contexts:
- {name: one, context: {cluster: c, user: u}}
- {name: two, context: {cluster: c, user: u}}
EOF
cat > "$tmp/probe" <<'EOF'
#!/usr/bin/env bash
a=$(kubectl config current-context)
kubectl config use-context two >/dev/null || exit 1
echo "$a>$(kubectl config current-context)"
EOF
chmod 644 "$tmp/config"
chmod 755 "$tmp/probe"
before=$(cat "$tmp/config")
out=$(docker run --rm --user 12345 -v "$tmp:/kube:ro" \
        -v "$tmp/probe:/usr/local/bin/k9s:ro" "$IMAGE" 2>&1)
if [[ $out == "one>two" && $(cat "$tmp/config") == "$before" ]]; then
  ok "context switch works on a read-only kubeconfig, as any uid"
else
  bad "read-only kubeconfig (got: $out)"
fi

echo "--- pty smoke through the image ---"
# smoke.sh runs its target with bash inside a pty, so hand it a launcher
cat > "$tmp/run.sh" <<EOF
exec docker run -it --rm -e K9L_DEMO=1 -e TERM -e K9L_CONFIG=/dev/null "$IMAGE" k9l
EOF
bash hack/smoke.sh "$tmp/run.sh" || fail=1

exit "$fail"
