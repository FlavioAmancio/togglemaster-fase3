#!/bin/bash
# Encerra o script imediatamente se qualquer comando retornar erro
set -euo pipefail

# Define o diretorio raiz do projeto com base na localizacao deste script
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${ROOT_DIR}/terraform"
REGION="us-east-1"

echo "=================================================================="
echo "🚀 INICIANDO BOOTSTRAP AUTOMATIZADO DO CLUSTER EKS & GITOPS"
echo "=================================================================="

# 1. Garante que a senha do banco foi informada sem estar hardcoded no arquivo
if [ -z "${TF_VAR_db_password:-}" ]; then
  read -rsp "Digite a senha definida para os bancos RDS (ex: ToggleMaster2024!): " DB_PASS
  echo ""
else
  DB_PASS="${TF_VAR_db_password}"
fi

# 2. Le dinamicamente os endpoints atuais gerados pelo Terraform (em JSON)
echo "1/7 -> Lendo endpoints atuais do Terraform State..."
TF_OUT=$(terraform -chdir="${TF_DIR}" output -json)

CLUSTER_NAME=$(echo "${TF_OUT}" | python3 -c "import sys,json; print(json.load(sys.stdin)['eks_cluster_name']['value'])")
AUTH_DB_HOST=$(echo "${TF_OUT}" | python3 -c "import sys,json; print(json.load(sys.stdin)['rds_endpoints']['value']['auth-db'])")
FLAG_DB_HOST=$(echo "${TF_OUT}" | python3 -c "import sys,json; print(json.load(sys.stdin)['rds_endpoints']['value']['flag-db'])")
TARGET_DB_HOST=$(echo "${TF_OUT}" | python3 -c "import sys,json; print(json.load(sys.stdin)['rds_endpoints']['value']['targeting-db'])")
REDIS_HOST=$(echo "${TF_OUT}" | python3 -c "import sys,json; print(json.load(sys.stdin)['redis_endpoint']['value'])")

echo "      Cluster EKS : ${CLUSTER_NAME}"
echo "      Redis Host  : ${REDIS_HOST}"

# 3. Atualiza o REDIS_URL no ConfigMap do GitOps caso o endpoint tenha mudado
echo "2/7 -> Atualizando REDIS_URL em gitops/apps/01-configmap.yaml..."
cd "${ROOT_DIR}"
sed -i "s|REDIS_URL:.*|REDIS_URL: \"redis://${REDIS_HOST}:6379\"|" gitops/apps/01-configmap.yaml

# Se houve mudanca no arquivo, faz commit e push com [skip ci] para nao disparar builds
if ! git diff --quiet gitops/apps/01-configmap.yaml; then
  git add gitops/apps/01-configmap.yaml
  git commit -m "chore(gitops): atualiza endpoint do ElastiCache Redis [skip ci]"
  git push
else
  echo "      ConfigMap ja esta com o endpoint atualizado."
fi

# 4. Conecta o kubectl local ao cluster EKS
echo "3/7 -> Conectando kubectl ao cluster EKS..."
aws eks update-kubeconfig --name "${CLUSTER_NAME}" --region "${REGION}"
kubectl get nodes

# 5. Cria o namespace e a Secret diretamente no cluster (sem expor senhas no Git)
echo "4/7 -> Criando namespace e Secret segura no Kubernetes..."
kubectl create namespace togglemaster --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic togglemaster-secrets \
  -n togglemaster \
  --from-literal=AUTH_DATABASE_URL="postgres://postgres:${DB_PASS}@${AUTH_DB_HOST}:5432/auth_db?sslmode=require" \
  --from-literal=FLAG_DATABASE_URL="postgres://postgres:${DB_PASS}@${FLAG_DB_HOST}:5432/flags_db?sslmode=require" \
  --from-literal=TARGETING_DATABASE_URL="postgres://postgres:${DB_PASS}@${TARGET_DB_HOST}:5432/targeting_db?sslmode=require" \
  --from-literal=MASTER_KEY='admin-secreto-123' \
  --from-literal=SERVICE_API_KEY='admin-secreto-123' \
  --dry-run=client -o yaml | kubectl apply -f -

# 6. Inicializa as tabelas nos 3 RDS privados usando um Pod temporario dentro da VPC
echo "5/7 -> Inicializando schemas SQL nos 3 bancos RDS privados..."
kubectl delete pod pg-init -n togglemaster --ignore-not-found=true >/dev/null 2>&1
kubectl run pg-init -n togglemaster --image=postgres:15-alpine --restart=Never -- sleep 300
kubectl wait --for=condition=Ready pod/pg-init -n togglemaster --timeout=120s

kubectl exec -i -n togglemaster pg-init -- env PGPASSWORD="${DB_PASS}" psql -h "${AUTH_DB_HOST}" -U postgres -d auth_db < "${ROOT_DIR}/services/auth-service/db/init.sql"
kubectl exec -i -n togglemaster pg-init -- env PGPASSWORD="${DB_PASS}" psql -h "${FLAG_DB_HOST}" -U postgres -d flags_db < "${ROOT_DIR}/services/flag-service/db/init.sql"
kubectl exec -i -n togglemaster pg-init -- env PGPASSWORD="${DB_PASS}" psql -h "${TARGET_DB_HOST}" -U postgres -d targeting_db < "${ROOT_DIR}/services/targeting-service/db/init.sql"

# Remove o pod temporario apos criar as tabelas
kubectl delete pod pg-init -n togglemaster

# 7. Instala Metrics Server, Nginx Ingress Controller e ArgoCD (via Helm)
echo "6/7 -> Instalando Metrics Server, Nginx Ingress e ArgoCD..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl patch deployment metrics-server -n kube-system --type 'json' \
  -p '[{"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--kubelet-insecure-tls"}]' || true

kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.10.1/deploy/static/provider/aws/deploy.yaml

helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd \
  --create-namespace \
  --set server.service.type=LoadBalancer \
  --set configs.params."server\.insecure"=true \
  --wait

# 8. Registra a Application do ToggleMaster no ArgoCD para iniciar o sync automatico
echo "7/7 -> Aplicando gitops/argocd-app.yaml no ArgoCD..."
kubectl apply -f "${ROOT_DIR}/gitops/argocd-app.yaml"

# Aguarda os dois Load Balancers receberem seus enderecos publicos da AWS
echo "⏳ Aguardando Load Balancers da AWS (ate 90s)..."
for i in $(seq 1 18); do
  ARGOCD_URL=$(kubectl get svc argocd-server -n argocd -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  INGRESS_URL=$(kubectl get svc ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  if [ -n "${ARGOCD_URL}" ] && [ -n "${INGRESS_URL}" ]; then
    break
  fi
  sleep 5
done

ARGOCD_PASS=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d)

echo ""
echo "=================================================================="
echo "✅ CLUSTER PRONTO E SINCRONIZADO VIA GITOPS!"
echo "=================================================================="
echo "🌐 ArgoCD UI     : http://${ARGOCD_URL}"
echo "👤 Usuario/Senha : admin / ${ARGOCD_PASS}"
echo "🚀 API (Ingress) : http://${INGRESS_URL}"
echo "=================================================================="
