#!/usr/bin/env bash
set -euo pipefail
test "$GITHUB_REF_NAME" = experiment/hosted-k3d
git config user.name 'PR15 experiment bot'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
curl -fsSL --retry 2 --max-time 80 https://github.com/k3d-io/k3d/releases/download/v5.8.3/k3d-linux-amd64 -o /tmp/k3d
curl -fsSL --retry 2 --max-time 80 https://dl.k8s.io/release/v1.35.9/bin/linux/amd64/kubectl -o /tmp/kubectl
chmod +x /tmp/k3d /tmp/kubectl
export PATH="/tmp:$PATH"
docker version
k3d version
kubectl version --client
k3d cluster create devops15 --image rancher/k3s:v1.35.9-k3s1 --api-port 127.0.0.1:6550 --k3s-arg '--disable=traefik@server:0' --k3s-arg '--disable=servicelb@server:0' --wait --timeout 180s
kubectl config current-context
kubectl get nodes
kubectl create namespace devops-demo
kubectl -n devops-demo apply -f k8s/
kubectl -n devops-demo rollout status deployment/demo-web --timeout=180s
kubectl -n devops-demo get deploy,pods,svc,endpointslice -o wide
http() {
  kubectl -n devops-demo port-forward --address 127.0.0.1 svc/demo-web 8080:80 > /tmp/port-forward.log 2>&1 &
  local forward=$! result=0
  curl --fail --silent --show-error --retry 8 --retry-connrefused --retry-delay 1 --max-time 4 http://127.0.0.1:8080/ || result=$?
  kill "$forward" 2>/dev/null || true
  wait "$forward" 2>/dev/null || true
  return "$result"
}
test "$(http)" = version=1.0.0
kubectl create namespace argocd
curl -fsSL --max-time 45 https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.1/manifests/install.yaml -o /tmp/argocd.yml
kubectl -n argocd apply --server-side --force-conflicts -f /tmp/argocd.yml
kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=120s
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=240s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=240s
kubectl -n argocd patch configmap argocd-cm --type merge -p '{"data":{"timeout.reconciliation":"15s","timeout.reconciliation.jitter":"0s"}}'
sed 's/targetRevision: main/targetRevision: experiment\/hosted-k3d/' argocd/application.yml | kubectl apply -f -
status() { kubectl -n argocd get app demo-web -o jsonpath='{.status.sync.revision} {.status.sync.status} {.status.health.status}'; }
await_health() {
  local sha
  sha=$(git rev-parse HEAD)
  printf "Waiting for Argo auto-sync of %s\n" "$sha"
  for attempt in {1..60}; do
    if (( attempt % 5 == 1 )); then
      kubectl -n argocd annotate app demo-web argocd.argoproj.io/refresh=hard --overwrite
    fi
    if [[ "$(status)" == "$sha Synced Healthy" ]]; then status; echo; return; fi
    sleep 4
  done
  kubectl -n argocd get app demo-web -o yaml
  return 1
}
await_health
sed -i 's/"1.0.0"/"1.1.0"/' k8s/deployment.yml
git commit -am 'feat: update demo version to 1.1.0'
git push origin HEAD
await_health
http
test "$(http)" = version=1.1.0
kubectl -n devops-demo get pods -o wide
kubectl -n devops-demo scale deploy/demo-web --replicas=1
kubectl -n devops-demo get deploy demo-web -o jsonpath='{.spec.replicas}{"\n"}'
for _ in {1..40}; do
  [[ "$(kubectl -n devops-demo get deploy demo-web -o jsonpath='{.spec.replicas}')" == 2 ]] && break
  sleep 3
done
test "$(kubectl -n devops-demo get deploy demo-web -o jsonpath='{.spec.replicas}')" = 2
await_health
kubectl -n devops-demo get deploy demo-web
sed -i 's/nginx:1.31.10-alpine/nginx:devops-nonexistent-15/' k8s/deployment.yml
git commit -am 'test: reproduce image pull failure'
git push origin HEAD
for _ in {1..45}; do
  kubectl -n argocd annotate app demo-web argocd.argoproj.io/refresh=hard --overwrite
  if kubectl -n devops-demo get pods | grep -E 'ErrImagePull|ImagePullBackOff'; then break; fi
  sleep 4
done
kubectl -n devops-demo get pods | grep -E 'ErrImagePull|ImagePullBackOff'
kubectl -n devops-demo describe pods > evidence/bad-image-pods.log
grep -E "Failed to pull image|manifest unknown|ImagePullBackOff" evidence/bad-image-pods.log || true
status; echo
git revert --no-edit HEAD
git push origin HEAD
await_health
kubectl -n devops-demo get deploy,pods,svc,endpointslice -o wide
http
test "$(http)" = version=1.1.0
