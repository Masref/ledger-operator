#!/bin/bash
set -e

echo "=== Ledger Operator Dev Setup ==="

# 1. Create k3d cluster
echo ""
echo ">>> Creating k3d cluster 'internal'..."
if k3d cluster list 2>/dev/null | grep -q "^internal "; then
  echo "Cluster 'internal' already exists, skipping creation"
  # Make sure kubectl is pointing to the right cluster
  kubectl config use-context k3d-internal
else
  k3d cluster create internal
fi

# 2. Install CRDs
echo ""
echo ">>> Installing CRDs..."
make install

# 3. Install PostgreSQL
echo ""
echo ">>> Installing PostgreSQL..."
if helm list | grep -q "postgres"; then
  echo "PostgreSQL already installed, skipping"
else
  helm install postgres oci://registry-1.docker.io/bitnamicharts/postgresql \
    --set auth.username=formance \
    --set auth.password=formance \
    --set auth.database=formance
fi

# Wait for PostgreSQL to be ready
echo ""
echo ">>> Waiting for PostgreSQL to be ready..."
kubectl wait --for=condition=ready pod -l app.kubernetes.io/name=postgresql --timeout=120s

# 4. Create Settings for database connection
echo ""
echo ">>> Creating database Settings..."
kubectl apply -f - <<EOF
apiVersion: formance.com/v1beta1
kind: Settings
metadata:
  name: databaseconfiguration0
spec:
  stacks:
  - "*"
  key: postgres.*.uri
  value: postgresql://formance:formance@postgres-postgresql.default:5432?disableSSLMode=true
EOF

# 5. Create a Stack
echo ""
echo ">>> Creating Stack 'stack0'..."
kubectl apply -f - <<EOF
apiVersion: formance.com/v1beta1
kind: Stack
metadata:
  name: stack0
spec: {}
EOF

# 6. Create a Ledger
echo ""
echo ">>> Creating Ledger 'stack0-ledger'..."
kubectl apply -f - <<EOF
apiVersion: formance.com/v1beta1
kind: Ledger
metadata:
  name: stack0-ledger
spec:
  stack: stack0
EOF

# 7. Create a Gateway
echo ""
echo ">>> Creating Gateway 'gateway0'..."
kubectl apply -f - <<EOF
apiVersion: formance.com/v1beta1
kind: Gateway
metadata:
  name: gateway0
spec:
  stack: stack0
EOF

echo ""
echo "=== Setup complete! ==="
echo ""
echo "To run the operator locally, execute:"
echo "  make run METRICS_BIND_ADDRESS=:8090"
echo ""
echo "To check resources:"
echo "  kubectl get stacks"
echo "  kubectl get ledgers"
echo "  kubectl get gateways"


make run METRICS_BIND_ADDRESS=:8090