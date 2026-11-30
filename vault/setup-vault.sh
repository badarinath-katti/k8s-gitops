#!/bin/bash
# =============================================================================
# Vault Setup Script
# Configures Vault auth, policies, and roles. Does NOT store secret values.
# Usage:
#   ./setup-vault.sh local   → configure local Vault (dev mode)
#   ./setup-vault.sh cloud   → configure HCP Vault (coming soon)
# =============================================================================

set -e  # exit on any error

MODE=${1:-local}

if [ "$MODE" = "local" ]; then
  export VAULT_ADDR="http://127.0.0.1:8200"
  export VAULT_TOKEN="root"
  VAULT_CMD="kubectl exec -n vault vault-0 -- sh -c"
  echo "Configuring local Vault at $VAULT_ADDR"
elif [ "$MODE" = "cloud" ]; then
  echo "HCP Vault not configured yet"
  exit 1
else
  echo "Usage: $0 [local|cloud]"
  exit 1
fi

# =============================================================================
# STEP 0 — Install Vault via Helm
# =============================================================================
echo ""
echo "==> Installing Vault..."
helm repo add hashicorp https://helm.releases.hashicorp.com
helm repo update
helm install vault hashicorp/vault \
  --namespace vault \
  --create-namespace \
  --set "server.dev.enabled=true"|| echo "Already installed"

echo "==> Waiting for Vault pod to be ready..."
kubectl wait --for=condition=ready pod/vault-0 -n vault --timeout=120s

# =============================================================================
# STEP 1 — Enable KV secrets engine
# =============================================================================
echo ""
echo "==> Enabling KV v2 secrets engine..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault secrets enable -path=secret kv-v2 2>/dev/null || echo 'Already enabled'"

# =============================================================================
# STEP 2 — Enable Kubernetes auth method
# =============================================================================
echo ""
echo "==> Enabling Kubernetes auth method..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault auth enable kubernetes 2>/dev/null || echo 'Already enabled'"

# =============================================================================
# STEP 3 — Configure Kubernetes auth
# =============================================================================
echo ""
echo "==> Configuring Kubernetes auth..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault write auth/kubernetes/config \
  kubernetes_host=https://\$KUBERNETES_SERVICE_HOST:\$KUBERNETES_SERVICE_PORT"

# =============================================================================
# STEP 4 — ESO policy (External Secrets Operator reads TLS + all app secrets)
# =============================================================================
echo ""
echo "==> Writing ESO policy..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault policy write eso-policy - <<'EOF'
path \"secret/data/myapp/*\" {
  capabilities = [\"read\"]
}
EOF"

# =============================================================================
# STEP 5 — ESO role (bound to external-secrets ServiceAccount)
# =============================================================================
echo ""
echo "==> Writing ESO role..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault write auth/kubernetes/role/eso-role \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  policies=eso-policy \
  ttl=5m"

# =============================================================================
# STEP 6 — PostgreSQL policy (Vault Agent reads DB credentials)
# =============================================================================
echo ""
echo "==> Writing PostgreSQL policy..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault policy write postgres-policy - <<'EOF'
path \"secret/data/myapp/postgres\" {
  capabilities = [\"read\"]
}
EOF"

# =============================================================================
# STEP 7 — PostgreSQL role (bound to postgres ServiceAccount)
# =============================================================================
echo ""
echo "==> Writing PostgreSQL role..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault write auth/kubernetes/role/postgres-role \
  bound_service_account_names=postgres \
  bound_service_account_namespaces=default \
  policies=postgres-policy \
  ttl=5m"

# =============================================================================
# STEP 8 — Books policy (Vault Agent reads books DB credentials)
# =============================================================================
echo ""
echo "==> Writing books policy..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault policy write books-policy - <<'EOF'
path \"secret/data/myapp/books-db\" {
  capabilities = [\"read\"]
}
EOF"

# =============================================================================
# STEP 9 — Books role
# =============================================================================
echo ""
echo "==> Writing books role..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault write auth/kubernetes/role/books-role \
  bound_service_account_names=books \
  bound_service_account_namespaces=default \
  policies=books-policy \
  ttl=5m"

# =============================================================================
# STEP 10 — Orders policy
# =============================================================================
echo ""
echo "==> Writing orders policy..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault policy write orders-policy - <<'EOF'
path \"secret/data/myapp/orders-db\" {
  capabilities = [\"read\"]
}
EOF"

# =============================================================================
# STEP 11 — Orders role
# =============================================================================
echo ""
echo "==> Writing orders role..."
$VAULT_CMD "VAULT_TOKEN=$VAULT_TOKEN VAULT_ADDR=$VAULT_ADDR \
  vault write auth/kubernetes/role/orders-role \
  bound_service_account_names=orders \
  bound_service_account_namespaces=default \
  policies=orders-policy \
  ttl=5m"

# =============================================================================
# DONE
# =============================================================================
echo ""
echo "============================================================"
echo "Vault configuration complete."
echo ""
echo "Next: store secret values manually (never in this script):"
echo ""
echo "  # TLS certificate"
echo "  kubectl cp tls.key vault/vault-0:/tmp/tls.key"
echo "  kubectl cp tls.crt vault/vault-0:/tmp/tls.crt"
echo "  kubectl exec -n vault vault-0 -- sh -c \\"
echo "    'VAULT_TOKEN=root vault kv put secret/myapp/tls private-key=@/tmp/tls.key'"
echo "  kubectl exec -n vault vault-0 -- sh -c \\"
echo "    'VAULT_TOKEN=root vault kv patch secret/myapp/tls certificate=@/tmp/tls.crt'"
echo ""
echo "  # Books DB password"
echo "  kubectl exec -n vault vault-0 -- sh -c \\"
echo "    'VAULT_TOKEN=root vault kv put secret/myapp/books-db password=<your-password>'"
echo ""
echo "  # Orders DB password"
echo "  kubectl exec -n vault vault-0 -- sh -c \\"
echo "    'VAULT_TOKEN=root vault kv put secret/myapp/orders-db password=<your-password>'"
echo "============================================================"
