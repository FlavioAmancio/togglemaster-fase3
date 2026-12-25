# TECH CHALLENGE - FASE 3: IaC (TERRAFORM), CI/CD, DEVSECOPS E GITOPS (ARGOCD)
**Curso:** Pós-Graduação em DevOps & Cloud Architecture

---

## 📋 DADOS DA ENTREGA
* **Participante:** Flávio Alan Nascimento Amâncio
* **RM:** rm376243
* **Discord:** flavioamancio8500
* **Repositório GitHub (Código, Terraform, Workflows e GitOps):** https://github.com/FlavioAmancio/togglemaster-fase3
* **Vídeo de Demonstração:** 

---

## 1. Visão Geral e Evolução Arquitetural

Na Fase 2, o ecossistema **ToggleMaster** (5 microsserviços distribuídos: `auth-service`, `flag-service`, `targeting-service`, `evaluation-service` e `analytics-service`) foi implantado na AWS Academy por meio de comandos manuais e scripts imperativos. Na **Fase 3**, adotamos a filosofia **"Se não está no código, não existe"**, eliminando configurações manuais e aplicando:

1. **Infraestrutura como Código (IaC):** Provisionamento completo e modularizado na AWS com **Terraform (`v1.17.2`)**, State Remoto seguro em **Amazon S3** com lock nativo (`use_lockfile = true`) e reaproveitamento da **`LabRole`** da AWS Academy.
2. **Integração Contínua & DevSecOps (CI):** 5 pipelines independentes no **GitHub Actions** com compilação, testes, análise estática (Lint), varredura de vulnerabilidades em código e dependências (**SAST** + **SCA** bloqueando falhas `CRITICAL` e `HIGH`), scan de imagem Docker e publicação no **Amazon ECR** com tag imutável vinculada ao hash do commit (`v1.0.0-<hash>`).
3. **Entrega Contínua & GitOps (CD):** Separação declarativa dos manifestos Kubernetes na pasta `gitops/`, atualização automática da tag de imagem pelo CI (com `[skip ci]`) e sincronização contínua e automática no **Amazon EKS** via **ArgoCD**.

---

## 2. Pilar 1 — Infraestrutura como Código (Terraform Comentado)

O código Terraform foi estruturado em `terraform/`, separando responsabilidades em **5 módulos reutilizáveis** (`network`, `ecr`, `async`, `databases`, `eks`).

### 2.1 Backend Remoto Seguro (`terraform/backend.tf`) e `LabRole` (`terraform/data.tf`)
Para atender ao requisito de não manter o `terraform.tfstate` localmente e respeitar as restrições de IAM da AWS Academy:
- Foi criado previamente o bucket `togglemaster-tfstate-395498503661` com **versionamento habilitado** e **bloqueio de acesso público**.
- Como a versão utilizada do Terraform (`>= 1.11`) suporta travamento nativo no S3, utilizou-se `use_lockfile = true`, dispensando a criação de uma tabela DynamoDB extra só para lock.

```hcl
# terraform/backend.tf
terraform {
  backend "s3" {
    bucket       = "togglemaster-tfstate-395498503661" # Bucket exclusivo com versionamento ativo
    key          = "prod/terraform.tfstate"            # Caminho do arquivo de estado dentro do S3
    region       = "us-east-1"                         # Regiao padrao do laboratorio AWS Academy
    use_lockfile = true                                # Trava nativa contra execucoes simultaneas
    encrypt      = true                                # Criptografia em repouso (AES-256) do estado
  }
}

# terraform/data.tf
# Como a AWS Academy proibe criar novas IAM Roles, importamos a LabRole existente:
data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

data "aws_caller_identity" "current" {}
2.2 Módulo network (terraform/modules/network/main.tf)
Provisiona 1 VPC (10.0.0.0/16), 2 Subnets Públicas e 2 Subnets Privadas distribuídas em duas Zonas de Disponibilidade (us-east-1a e us-east-1b, exigência do EKS), além de 1 Internet Gateway e Route Tables.
Decisão FinOps e Arquitetural: Optou-se por não provisionar NAT Gateways (que possuem custo fixo por hora) alocando os nós do EKS nas Subnets Públicas (com tag kubernetes.io/role/elb = "1" para o Load Balancer) e mantendo os bancos RDS e o Redis isolados nas Subnets Privadas (kubernetes.io/role/internal-elb = "1").
Hcl
# Trecho comentado de terraform/modules/network/main.tf
resource "aws_vpc" "this" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true # Necessario para resolucao DNS interna (ex: endpoints RDS/EKS)
  enable_dns_hostnames = true
  tags                 = { Name = "${var.project_name}-vpc" }
}

# Subnets publicas com map_public_ip_on_launch = true e tag para Load Balancers externos
resource "aws_subnet" "public" {
  for_each                = local.public_subnets
  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = true
  tags = {
    Name                     = "${var.project_name}-public-${each.key}"
    "kubernetes.io/role/elb" = "1" # Obrigatorio para o Nginx/ArgoCD criarem NLBs publicos
  }
}
2.3 Módulo ecr e Módulo async (terraform/modules/ecr e modules/async)
ecr: Cria os 5 repositórios usando loop for_each, evitando código duplicado, com scan_on_push = true (boas práticas DevSecOps) e force_delete = true (permite terraform destroy limpo mesmo com imagens armazenadas).
async: Cria a fila SQS Standard (togglemaster-events) e a tabela DynamoDB (ToggleMasterAnalytics, chave event_id String, modo PAY_PER_REQUEST para escalar sem throttling e sem custo fixo ocioso).
Hcl
# terraform/modules/ecr/main.tf
resource "aws_ecr_repository" "this" {
  for_each     = var.services # Cria os 5 repositorios em um unico bloco com loop
  name         = each.value
  force_delete = true         # Permite destruir o repositorio mesmo contendo imagens

  image_scanning_configuration {
    scan_on_push = true       # Dispara analise automatica de vulnerabilidades ao receber imagem
  }
}
2.4 Módulo databases (terraform/modules/databases/main.tf)
Provisiona 3 instâncias RDS PostgreSQL 15 independentes (auth-db, flag-db, targeting-db, classe db.t3.micro) e 1 cluster ElastiCache Redis (cache.t3.micro), todos isolados nas Subnets Privadas (publicly_accessible = false).
Segurança de Rede e Credenciais: O Security Group libera as portas 5432 e 6379 exclusivamente para o CIDR da própria VPC (10.0.0.0/16). A senha (db_password) entra como variável sensitive = true via TF_VAR_db_password, nunca gravada em código.
Hcl
2.5 Módulo eks (terraform/modules/eks/main.tf) — Resolução Nativa do IMDSv2
Provisiona o cluster togglemaster-cluster e o Managed Node Group (t3.medium, Auto Scaling: mínimo 1, desejado 2, máximo 4) vinculados à LabRole.
Decisão de Engenharia Crítica: Na Fase 2, os pods não conseguiam acessar SQS e DynamoDB porque o IMDSv2 das instâncias EC2 possuía hop_limit = 1 por padrão. Na Fase 3, resolvemos isso nativamente via IaC acoplando um aws_launch_template com http_put_response_hop_limit = 2.
Hcl
# Trecho comentado de terraform/modules/eks/main.tf
resource "aws_launch_template" "nodes" {
  name_prefix = "${var.project_name}-eks-node-"

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # Exige IMDSv2 por seguranca
    http_put_response_hop_limit = 2          # Permite que pods (1 salto extra de rede) herdem a LabRole!
  }
}

resource "aws_eks_node_group" "this" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.project_name}-nodegroup"
  node_role_arn   = var.lab_role_arn # Usa a LabRole existente da AWS Academy
  subnet_ids      = var.public_subnet_ids
  instance_types  = ["t3.medium"]

  scaling_config {
    desired_size = 2
    min_size     = 1
    max_size     = 4
  }

  launch_template {
    id      = aws_launch_template.nodes.id
    version = aws_launch_template.nodes.latest_version
  }
}
3. Pilar 2 — Pipelines de CI & DevSecOps (GitHub Actions)
Foram criados 5 workflows independentes em .github/workflows/ (ci-auth.yml, ci-flag.yml, ci-targeting.yml, ci-evaluation.yml e ci-analytics.yml), acionados por Pull Request e Push na branch main (filtrados via paths: para rodar apenas o pipeline do serviço alterado, além de workflow_dispatch).
Cada pipeline executa 4 estágios sequenciais:
1. Build & Unit Test: Compilação (go build / py_compile) e validação de testes unitários (go test / unittest).
2. Linter: Análise estática de qualidade com golangci-lint (Go) e flake8 (Python).
3. Security Scan (SCA & SAST):
SCA: trivy fs --severity CRITICAL --exit-code 1 (varre dependências go.mod e requirements.txt e trava o pipeline caso encontre qualquer vulnerabilidade CRITICAL).
SAST: gosec (Go) e bandit -r . -lll -ii (Python, bloqueando falhas de severidade HIGH).
4. Docker Build, Container Scan, Push ECR & GitOps (executa somente em Push na main, após os 3 jobs anteriores passarem):
Autentica na AWS usando os Secrets (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, AWS_SESSION_TOKEN);
Constrói a imagem Docker com tag imutável v1.0.0-<7-digitos-do-commit>;
Executa trivy image --severity CRITICAL --exit-code 1 antes de enviar ao ECR;
Atualiza automaticamente a linha image: no gitops/apps/<servico>/deployment.yaml e faz git commit com [skip ci] e git pull --rebase (evitando loop infinito e conflito entre builds simultâneos).
Yaml
# Trecho comentado representativo (.github/workflows/ci-flag.yml)
permissions:
  contents: write # Permite que o GitHub Actions atualize a tag no diretorio gitops/

jobs:
  security-scan:
    name: 3. Security Scan (SCA Trivy + SAST bandit)
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with: { python-version: '3.11' }
      - name: Trivy SCA (FS Scan - Bloqueia CRITICAL)
        run: |
          # Instala binario oficial do Trivy e bloqueia (exit-code 1) se houver CVE CRITICAL
          curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sudo sh -s -- -b /usr/local/bin
          trivy fs --severity CRITICAL --exit-code 1 ./${{ env.SERVICE_PATH }}
      - name: bandit SAST (Codigo Python)
        working-directory: ${{ env.SERVICE_PATH }}
        run: |
          pip install --no-cache-dir bandit
          bandit -r . -lll -ii # Bloqueia falhas de seguranca de severidade HIGH (ex: Command Injection)

  docker-build-push:
    needs: [build-and-test, lint, security-scan] # So roda se Build, Lint e Seguranca passarem
    if: github.event_name != 'pull_request'      # Nao publica em ECR nem altera GitOps em PR aberto
    # ... (login ECR, docker build, trivy image scan, docker push) ...
      - name: Atualizar tag no GitOps (ArgoCD)
        run: |
          git config user.name "github-actions[bot]"
          git config user.email "github-actions[bot]@users.noreply.github.com"
          sed -i "s|image: .*${{ env.SERVICE_NAME }}:.*|image: ${{ steps.login-ecr.outputs.registry }}/${{ env.SERVICE_NAME }}:${{ steps.vars.outputs.IMAGE_TAG }}|" gitops/apps/${{ env.SERVICE_NAME }}/deployment.yaml
          git add gitops/apps/${{ env.SERVICE_NAME }}/deployment.yaml
          if ! git diff --staged --quiet; then
            git commit -m "chore(gitops): update ${{ env.SERVICE_NAME }} to ${{ steps.vars.outputs.IMAGE_TAG }} [skip ci]"
            git pull --rebase origin main # Evita conflito caso outros servicos tenham atualizado o repo ao mesmo tempo
            git push
          fi

## 4. Pilar 3 — Entrega Contínua (CD), GitOps com ArgoCD e Gestão de Secrets

Para eliminar o `kubectl apply` manual das máquinas locais, os manifestos Kubernetes foram isolados no diretório `gitops/` e gerenciados pelo **ArgoCD** instalado no EKS via Helm.

### 4.1 Manifesto da Aplicação ArgoCD (`gitops/argocd-app.yaml`)
```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: togglemaster
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/FlavioAmancio/togglemaster-fase3.git
    targetRevision: main
    path: gitops/apps
    directory:
      recurse: true # Faz o ArgoCD varrer todas as subpastas (auth, flag, targeting, evaluation, analytics)
  destination:
    server: https://kubernetes.default.svc
    namespace: togglemaster
  syncPolicy:
    automated:
      prune: true    # Remove do cluster recursos apagados do Git
      selfHeal: true # Corrige automaticamente qualquer alteracao manual indevida no cluster
    syncOptions:
      - CreateNamespace=true
```

### 4.2 Segurança no GitOps: Por que NÃO salvar `Secret` em Base64 no Git?
Um dos problemas da arquitetura anterior era a exposição de credenciais em arquivos de texto. Como **Base64 é apenas codificação (e não criptografia)**, versionar `secret.yaml` no GitHub exporia senhas de banco a qualquer pessoa com acesso ao repositório e dispararia alertas nos scanners (`Trivy`).
- **Solução adotada no laboratório:** Os `deployment.yaml` dentro de `gitops/apps/` referenciam `secretKeyRef: name: togglemaster-secrets`, mas o segredo real **não** existe no GitHub — ele é injetado diretamente no cluster durante o provisionamento pelo script `bootstrap-cluster.sh` (lendo `TF_VAR_db_password`).
- **Evolução recomendada para produção corporativa:** Utilização do **External Secrets Operator (ESO)** integrado ao **AWS Secrets Manager** (ou **Sealed Secrets**), mantendo referências declarativas seguras no GitOps sem custos adicionais no laboratório da AWS Academy.

### 4.3 Boas Práticas nos Manifestos (`gitops/apps/`)
- Isolamento no namespace `togglemaster` (`00-namespace.yaml`);
- `01-configmap.yaml` contendo apenas parâmetros não sensíveis (URL SQS, tabela DynamoDB, região, DNS internos `*.svc.cluster.local` e `REDIS_URL`);
- Todos os 5 `deployment.yaml` possuem `resources` (`requests` e `limits`), `livenessProbe` e `readinessProbe` no endpoint `/health`, e `imagePullPolicy: IfNotPresent` combinada com tags imutáveis por hash de commit (`v1.0.0-<hash>`);
- `evaluation-service` e `analytics-service` possuem manifestos `hpa.yaml` (`autoscaling/v2`, meta de 70% de CPU) e o `ingress.yaml` expõe as rotas `/admin`, `/validate`, `/flags`, `/rules` e `/evaluate` via **Nginx Ingress Controller** (Network Load Balancer AWS).

---

## 5. Automação Pós-Terraform (`scripts/` Comentados)

Para garantir 100% de reprodutibilidade ao destruir e recriar o ambiente via Terraform (já que os endpoints gerados para RDS e Redis mudam a cada novo `apply`), foram criados **3 scripts Shell comentados linha a linha**:

1. **`scripts/bootstrap-cluster.sh` (Provisionamento completo pós-Terraform em 1 comando):**
   - Lê dinamicamente `terraform output -json` (nome do cluster EKS, hostnames dos 3 RDS e do Redis);
   - Atualiza o `REDIS_URL` no `gitops/apps/01-configmap.yaml` e faz `git commit` + `git push` com `[skip ci]`;
   - Configura o `kubeconfig` local (`aws eks update-kubeconfig`);
   - Cria o namespace `togglemaster` e injeta o `togglemaster-secrets` diretamente no cluster;
   - Sobe um Pod temporário `postgres:15-alpine` **dentro da própria VPC** para executar os 3 scripts `db/init.sql` nos bancos RDS privados (mantendo os bancos sem IP público!), removendo o Pod ao final;
   - Instala **Metrics Server** (com `--kubelet-insecure-tls`), **Nginx Ingress Controller** e **ArgoCD** via Helm (`LoadBalancer` + `server.insecure=true`);
   - Aplica `gitops/argocd-app.yaml`, aguarda os Load Balancers da AWS e imprime no terminal as URLs públicas e a senha de `admin` do ArgoCD.

2. **`scripts/seed-demo-data.sh` (Massa de testes ponta a ponta):**
   - Consulta o Load Balancer do Ingress, cria uma API Key no `auth-service`, cadastra a flag `enable-new-dashboard` no `flag-service`, cria a regra de 50% no `targeting-service`, atualiza a `SERVICE_API_KEY` do `evaluation-service`, executa chamadas `/evaluate` e confirma a gravação assíncrona dos eventos no **DynamoDB** via SQS.

3. **`scripts/destroy-heavy.sh` (Governança FinOps / Economia de Créditos):**
   - Remove previamente os Services do tipo `LoadBalancer` no Kubernetes (evitando recursos órfãos que travam a exclusão da VPC) e executa `terraform destroy -target=module.eks -target=module.databases`, desligando apenas os recursos de cobrança horária (EKS + 3 RDS + Redis) enquanto preserva VPC, 5 ECRs (com imagens), SQS e DynamoDB intactos.

---

## 6. Desafios Reais Encontrados, Diagnósticos e Decisões Técnicas

Durante o desenvolvimento e validação em ambiente real na AWS Academy, foram diagnosticados e resolvidos **7 desafios técnicos**:

1. **Falha na Action `aquasecurity/trivy-action@0.28.0` no GitHub Actions:**
   - *Sintoma:* O Job `3. Security Scan` falhava em 1 segundo com `unable to find version '0.28.0'`.
   - *Causa e Solução:* Incompatibilidade de referência da tag da Action externa. Substituiu-se pela instalação direta do binário oficial do **Trivy (`v0.77.0`)** via script oficial da Aqua Security, tornando o passo imune a mudanças de tags de wrapper.

2. **Rejeição pelo Linter Python (`flake8`) no `targeting-service`:**
   - *Sintoma:* `flake8` falhou com `F401 'json' imported but unused` na linha 5 de `services/targeting-service/app.py`, além de avisos estéticos PEP8 (`E261`, `E302`, `E701`, `W292`) no código herdado.
   - *Solução:* Removido o `import json` não utilizado do código-fonte e ajustado o `flake8` no workflow para focar em erros críticos reais (`--select=E9,F63,F7,F82,F401`).

3. **Pacote Obsoleto no Go detectado pelo `golangci-lint` (`evaluation-service`):**
   - *Sintoma:* Erro `SA1019: "io/ioutil" has been deprecated since Go 1.19 (staticcheck)` no arquivo `evaluator.go`.
   - *Solução:* Refatorado `evaluator.go` substituindo `"io/ioutil"` e `ioutil.ReadAll` pelo pacote moderno `"io"` e `io.ReadAll`.

4. **Vulnerabilidade `CRITICAL` Real Bloqueada pelo Trivy (`CVE-2025-68121`) no `auth-service`:**
   - *Sintoma:* Durante o Container Scan, o **Trivy** identificou e bloqueou com `exit code 1` uma vulnerabilidade **CRITICAL** na biblioteca padrão Go (`stdlib v1.22.12`, falha de validação de certificado TLS durante retomada de sessão, corrigida a partir do Go `1.24.13` / `1.25.7`), além de alertar que o sistema base `alpine:3.19.9` não possuía mais suporte oficial.
   - *Solução:* Atualizados os Dockerfiles dos serviços em Go (`auth-service` e `evaluation-service`) para `FROM golang:1.25-alpine` (build) e `FROM alpine:3.21` (runtime), eliminando a CVE crítica e validando na prática a eficácia da regra de bloqueio DevSecOps.

5. **Validação de Bloqueio SAST (`bandit`) vs. Falso Negativo com Literal Estático:**
   - *Sintoma:* Ao testar uma função insegura com `subprocess.run('echo debug', shell=True)`, o `bandit -lll` (severidade `HIGH`) não travou porque a string era um literal fixo sem entrada variável.
   - *Solução:* Ao ajustar a simulação para receber parâmetro dinâmico (`subprocess.run(f'echo {cmd}', shell=True)`), o `bandit` detectou risco `HIGH` de *Command Injection* (`B602`), bloqueando o Estágio 3 e impedindo o push no ECR. Após remover a função insegura, o pipeline passou os 4 estágios, publicou a nova tag no ECR, atualizou o `gitops/` e o **ArgoCD** sincronizou automaticamente o novo Pod no EKS.

6. **Expansão de Histórico do Bash (`!`) ao Criar a Secret com Senha:**
   - *Sintoma:* Ao passar a senha `ToggleMaster2024!` dentro de aspas duplas (`"..."`) no comando `kubectl create secret`, o Bash interpretou `!@togglemaster` como expansão de histórico (`bash: !@togglemaster: event not found`), omitindo as 3 URLs dos bancos RDS.
   - *Solução:* Corrigido para uso de aspas simples (`'...'`) na validação manual e encapsulamento seguro em variável (`"${DB_PASS}"`) dentro do `scripts/bootstrap-cluster.sh`.

7. **Limitações da AWS Academy (`LabRole`, IMDSv2 e FinOps):**
   - *Restrições:* Impossibilidade de criar IAM Roles/Policies e limite de créditos do laboratório (o ambiente anterior havia atingido o teto de orçamento).
   - *Soluções:* Uso exclusivo da `LabRole` via `data source` no Terraform; resolução definitiva do erro de credenciais IMDSv2 em pods via `http_put_response_hop_limit = 2` no `aws_launch_template` do EKS; eliminação de NAT Gateways; uso de `use_lockfile = true` no S3 (evitando tabela DynamoDB extra); e criação do `scripts/destroy-heavy.sh` para desligar RDS/Redis/EKS fora das janelas de teste e gravação.

---

## 7. Estimativa de Custos Mensais na AWS (us-east-1)

Para estimativa em operação contínua mensal (730 horas/mês na região `us-east-1` - N. Virginia) pela Calculadora oficial da AWS (`calculator.aws`):
* **1x Cluster EKS** (Control Plane) + **2x EC2 `t3.medium`** (20 GB EBS gp3 cada)
* **3x Amazon RDS PostgreSQL `db.t3.micro`** (Single-AZ, 20 GB cada, sem backup)
* **1x Amazon ElastiCache Redis `cache.t3.micro`**
* **Amazon ECR** (2 GB armazenamento), **SQS Standard**, **DynamoDB On-Demand** e **S3** (1 GB para `tfstate`) + **Network Load Balancers (Ingress + ArgoCD)**

---

## 8. Conclusão

A Fase 3 consolidou a transição completa do **ToggleMaster** para um ciclo de entrega moderno, seguro e automatizado. Toda a infraestrutura em nuvem está descrita e versionada em **Terraform** com estado remoto protegido em S3; todas as alterações de código passam por validação automática de qualidade, SAST, SCA e Container Scan no **GitHub Actions**; e a implantação no **Amazon EKS** ocorre de forma declarativa e contínua via **GitOps com ArgoCD**, eliminando intervenções manuais em produção.