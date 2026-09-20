# Deploying ARES

Manifests for deploying the ARES web UI to the k8s cluster. The image is
served by nginx and built from `dist/` (Vite output) — see the repo-root
`Dockerfile` and `nginx.conf`.

Public URL: <https://archelab.idrago.org>
Registry:   `mc1-bigdata.polito.it:5001/polismartdata/ares`

## Prerequisites (one-time setup)

1. **kubeconfig** — make sure `KUBECONFIG` points at a file that exists, or
   unset it to use `~/.kube/config`. 
   ```bash
   kubectl config current-context   # sanity check
   ```

2. **Trust the registry CA.** The registry uses an internal cert. Either trust
   it properly (preferred):
   ```bash
   sudo mkdir -p /etc/docker/certs.d/mc1-bigdata.polito.it:5001
   openssl s_client -showcerts -connect mc1-bigdata.polito.it:5001 </dev/null 2>/dev/null \
     | sudo tee /etc/docker/certs.d/mc1-bigdata.polito.it:5001/ca.crt >/dev/null
   sudo systemctl restart docker
   ```
   or add it to `/etc/docker/daemon.json` under `"insecure-registries"` and
   restart Docker.

3. **Log in to the registry.** Env vars are ignored by `docker push`; you need
   a real login (credentials are stored in `~/.docker/config.json`):
   ```bash
   docker login mc1-bigdata.polito.it:5001
   ```

## Build, push, deploy

From the repo root:

```bash
REGISTRY=mc1-bigdata.polito.it:5001
IMAGE=$REGISTRY/polismartdata/ares
TAG=$(git rev-parse --short HEAD)

# 1. Build the frontend bundle (Dockerfile copies dist/ in)
npm ci
npm run build

# 2. Build & push the image
docker build -t $IMAGE:$TAG -t $IMAGE:latest .
docker push $IMAGE:$TAG
docker push $IMAGE:latest

# 3. Point deployment.yaml at the new tag, then deploy everything
#    (the script generates ConfigMap ares-nginx from ../nginx.conf, applies the
#    manifests, restarts and waits)
k8s/deploy.sh --diff     # read what would change
k8s/deploy.sh
```

`deployment.yaml` pins an explicit tag rather than `:latest`, so bump it in the
file when you push a new image: that is what makes "which build is running" an
answerable question. Applying a file at a time is deliberate — concatenating
manifests into one `kubectl apply -f -` without a `---` between them silently
merges them into a single object.

## How it runs (and what to keep in step)

The pod is locked down and the manifests depend on each other:

| | |
|---|---|
| runs as | uid/gid 101 (the image's `nginx` user), `runAsNonRoot`, all capabilities dropped, `seccompProfile: RuntimeDefault` |
| filesystem | read-only root; `emptyDir` on `/run` (pid), `/var/cache/nginx` (temp), `/tmp` |
| port | **8080**, not 80: an unprivileged process cannot bind below 1024. The Service still publishes 80 |
| config | ConfigMap `ares-nginx`, generated from `../nginx.conf`, mounted over `/etc/nginx/conf.d` |
| API access | none: `automountServiceAccountToken: false`, no ServiceAccount, no RBAC |
| network | `networkpolicy.yaml`: only the Traefik pods in `kube-system` may reach 8080, and the pod may open **no** outbound connection at all — not even DNS. A static site with no backend needs none |
| ingress | `ingressClassName: traefik` — this cluster runs Traefik, not nginx-ingress |

Change the listen port in `nginx.conf` and you must change `containerPort`, both
probes and the Service `targetPort` with it. Add any outbound dependency to the
app and it will fail closed until `networkpolicy.yaml` allows it.

If your laptop is arm64 and the cluster is amd64, replace step 2 with:

```bash
docker buildx build --platform linux/amd64 --push \
  -t $IMAGE:$TAG -t $IMAGE:latest .
```
