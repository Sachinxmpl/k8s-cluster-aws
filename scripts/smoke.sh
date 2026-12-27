#!/usr/bin/env bash

# Prove the cluster works, lowest layer first. Exits non-zero at the first failure and says which layer to look at. 
# Needs at least two workers.

set -euo pipefail

cd "$(dirname "$0")/.."

ns=klab-smoke
k() { kubectl --namespace "$ns" "$@"; }
from_client() { k exec client -- /agnhost connect --timeout=3s "$@"; }
step() { printf '\n==> %s\n' "$*"; }
ok() { printf '    ok: %s\n' "$*"; }
fail() {
  printf '\nFAIL: %s\n' "$*" >&2
  exit 1
}

# retry SECONDS COMMAND...: succeed as soon as COMMAND does, give up after SECONDS.
retry() {
  local deadline=$((SECONDS + $1))
  shift
  until "$@"; do
    ((SECONDS < deadline)) || return 1
    sleep 1
  done
}
reaches() { from_client "$@" >/dev/null 2>&1; }
blocked() { ! from_client "$@" >/dev/null 2>&1; }

# Clean up however the script ends: success, failure or Ctrl-C.
trap 'kubectl delete namespace "$ns" --ignore-not-found --wait=false >/dev/null' EXIT

step "1. Nodes and Calico are ready"
kubectl wait node --all --for=condition=Ready --timeout=120s >/dev/null ||
  fail "a node is not Ready (look at kubelet on that node)"
kubectl wait tigerastatus --all --for=condition=Available --timeout=120s >/dev/null ||
  fail "Calico is not Available (kubectl get tigerastatus)"
ok "$(kubectl get nodes --no-headers | wc -l) nodes Ready, Calico Available"

step "Deploying the test workload in namespace $ns"
kubectl delete namespace "$ns" --ignore-not-found --wait=true >/dev/null # leftovers from an aborted run
kubectl create namespace "$ns" >/dev/null
k apply -f tests/smoke/web.yaml >/dev/null
k rollout status deployment/web --timeout=180s >/dev/null ||
  fail "web pods did not become Ready (kubectl -n $ns get pods)"
k wait pod/client --for=condition=Ready --timeout=180s >/dev/null ||
  fail "client pod did not become Ready"

step "2. Pod-to-pod traffic across nodes"
client_node=$(k get pod client -o jsonpath='{.spec.nodeName}')
web_nodes=$(k get pods -l app=web -o jsonpath='{.items[*].spec.nodeName}' | tr ' ' '\n' | sort -u | wc -l)
((web_nodes >= 2)) || fail "both web pods landed on one node; the cross-node test would prove nothing"

while read -r ip node; do
  reaches "$ip:8080" ||
    fail "client on $client_node cannot reach web pod $ip on $node (IPIP protocol 4, BGP 179)"
  ok "client on $client_node -> $ip:8080 on $node"
done < <(k get pods -l app=web -o jsonpath='{range .items[*]}{.status.podIP} {.spec.nodeName}{"\n"}{end}')

step "3. DNS and the Service"
reaches web:80 || fail "client cannot reach web:80 (CoreDNS, kube-proxy)"
ok "web:80 resolves and routes to a web pod"

step "4. NetworkPolicy is enforced"
k apply -f tests/smoke/policies/deny-all.yaml >/dev/null
retry 15 blocked web:80 || fail "traffic still passes through a deny-all policy (Calico policy)"
ok "deny-all blocks client -> web"

k apply -f tests/smoke/policies/allow-client.yaml >/dev/null
retry 15 reaches web:80 || fail "allow rule did not restore client -> web"
ok "allow-client-to-web lets it through again"

printf '\nSmoke test passed.\n'
