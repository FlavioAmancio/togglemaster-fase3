#!/bin/bash
# Cria chave de API, feature flag, regra de 50%, configura o evaluation-service
# e valida eventos gravados no DynamoDB.
set -euo pipefail

# Busca automaticamente a URL publica do Load Balancer do Nginx Ingress
INGRESS_HOST=$(kubectl get svc ingress-nginx-controller -n ingress-nginx -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
INGRESS_URL="http://${INGRESS_HOST}"

echo "🌐 Testando pela URL do Ingress: ${INGRESS_URL}"

# 1. Aguarda o auth-service e flag-service responderem pelo Load Balancer
echo "⏳ Aguardando APIs responderem..."
until curl -sf "${INGRESS_URL}/flags" >/dev/null 2>&1 || [ "$(curl -s -o /dev/null -w '%{http_code}' "${INGRESS_URL}/flags")" = "401" ]; do
  sleep 5
done

# 2. Cria uma chave de API usando a MASTER_KEY
echo "1/5 -> Criando API Key no auth-service..."
KEY_JSON=$(curl -s -X POST "${INGRESS_URL}/admin/keys" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer admin-secreto-123" \
  -d '{"name": "chave-demo-fase3"}')
echo "      Resposta: ${KEY_JSON}"

API_KEY=$(echo "${KEY_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin)['key'])")

# 3. Cria uma feature flag de exemplo no flag-service
echo "2/5 -> Criando flag 'enable-new-dashboard' no flag-service..."
curl -s -X POST "${INGRESS_URL}/flags" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${API_KEY}" \
  -d '{"name": "enable-new-dashboard", "description": "Ativa novo dashboard", "is_enabled": true}'
echo ""

# 4. Cria uma regra de segmentacao (50% dos usuarios) no targeting-service
echo "3/5 -> Criando regra de 50% no targeting-service..."
curl -s -X POST "${INGRESS_URL}/rules" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${API_KEY}" \
  -d '{"flag_name": "enable-new-dashboard", "is_enabled": true, "rules": {"type": "PERCENTAGE", "value": 50}}'
echo ""

# 5. Atualiza a SERVICE_API_KEY na Secret e reinicia o evaluation-service
echo "4/5 -> Atualizando Secret do evaluation-service..."
kubectl patch secret togglemaster-secrets -n togglemaster \
  -p "{\"stringData\":{\"SERVICE_API_KEY\":\"${API_KEY}\"}}"
kubectl rollout restart deployment/evaluation-service -n togglemaster
kubectl rollout status deployment/evaluation-service -n togglemaster

# 6. Dispara avaliacoes reais e verifica gravacao no DynamoDB
echo "5/5 -> Testando /evaluate e conferindo DynamoDB..."
curl -s "${INGRESS_URL}/evaluate?user_id=demo-1&flag_name=enable-new-dashboard"
echo ""
curl -s "${INGRESS_URL}/evaluate?user_id=demo-2&flag_name=enable-new-dashboard"
echo ""

sleep 5
aws dynamodb scan --table-name ToggleMasterAnalytics --select "COUNT" --region us-east-1
echo "✅ Dados de demonstracao prontos!"
