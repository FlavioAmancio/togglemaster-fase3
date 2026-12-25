#!/bin/bash
# Destroi apenas os recursos que cobram por hora (EKS + RDS + ElastiCache),
# mantendo VPC, 5 ECRs (com imagens), SQS e DynamoDB intactos!
# Assim, quando voce subir novamente no dia do video, o deploy e muito mais rapido.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${ROOT_DIR}/terraform"

if [ -z "${TF_VAR_db_password:-}" ]; then
  export TF_VAR_db_password="ToggleMaster2024!"
fi

echo "🧹 Removendo Load Balancers do Kubernetes antes de destruir o EKS..."
kubectl delete application togglemaster -n argocd --ignore-not-found=true || true
kubectl delete svc ingress-nginx-controller -n ingress-nginx --ignore-not-found=true || true
kubectl delete svc argocd-server -n argocd --ignore-not-found=true || true
sleep 15

echo "💣 Destruindo apenas module.eks e module.databases (preservando Rede, ECR, SQS e DynamoDB)..."
terraform -chdir="${TF_DIR}" destroy \
  -target=module.eks \
  -target=module.databases
