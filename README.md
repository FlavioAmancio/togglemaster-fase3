# 🚀 ToggleMaster — Fase 3: IaC (Terraform), DevSecOps (CI) & GitOps (ArgoCD)

Este repositório contém a automação completa da infraestrutura e do ciclo de vida dos **5 microsserviços** do ecossistema **ToggleMaster** na **AWS Academy**, evoluindo a arquitetura da Fase 2 para o modelo *"Se não está no código, não existe"*:

- **Infraestrutura Imutável (IaC):** Terraform modularizado com State Remoto em Bucket S3 (`use_lockfile = true`) e uso da `LabRole`.
- **Integração Contínua & DevSecOps (CI):** Pipelines no GitHub Actions por microsserviço (Build/Test, Lint, SAST, SCA com Trivy bloqueando `CRITICAL`, Container Scan e Push no ECR).
- **Entrega Contínua (CD / GitOps):** Atualização automática das tags nos manifestos Kubernetes (`gitops/`) pelo CI e sincronização contínua no **Amazon EKS** via **ArgoCD**.

---

## 📁 Estrutura do Repositório

~~~text
togglemaster-fase3/
├── .cursor/rules/            # Regras de governanca e economia para o Cursor AI
├── .github/workflows/        # 5 pipelines independentes de CI & DevSecOps (GitHub Actions)
│   ├── ci-auth.yml
│   ├── ci-flag.yml
│   ├── ci-targeting.yml
│   ├── ci-evaluation.yml
│   └── ci-analytics.yml
├── gitops/                   # Manifestos Kubernetes monitorados pelo ArgoCD
│   ├── argocd-app.yaml       # Definicao da Application do ArgoCD (sync automatico)
│   └── apps/
│       ├── 00-namespace.yaml
│       ├── 01-configmap.yaml
│       ├── ingress.yaml
│       ├── auth-service/
│       ├── flag-service/
│       ├── targeting-service/
│       ├── evaluation-service/
│       └── analytics-service/
├── scripts/                  # Automacoes pos-Terraform comentadas linha a linha
│   ├── bootstrap-cluster.sh  # Configura kubectl, Secrets, schemas RDS, Metrics, Ingress e ArgoCD
│   ├── seed-demo-data.sh     # Cria chave, flag, regra 50% e valida escrita no DynamoDB
│   └── destroy-heavy.sh      # Destroi apenas RDS + Redis + EKS para economia FinOps
├── services/                 # Codigo-fonte e Dockerfiles dos 5 microsservicos (Go e Python)
└── terraform/                # Codigo Terraform modularizado (AWS Academy)
    ├── backend.tf            # Backend remoto S3 com lock nativo (use_lockfile = true)
    ├── data.tf               # Leitura da LabRole existente (sem criar Roles IAM)
    ├── main.tf / variables.tf / outputs.tf / versions.tf
    └── modules/
        ├── network/          # VPC, Subnets Publicas/Privadas, IGW e Route Tables
        ├── ecr/              # 5 repositorios ECR com scan_on_push e force_delete
        ├── async/            # Fila SQS Standard e Tabela DynamoDB (ToggleMasterAnalytics)
        ├── databases/        # 3 RDS PostgreSQL (privados) + ElastiCache Redis + SG restrito
        └── eks/              # Cluster EKS + Node Group + Launch Template (IMDSv2 hop_limit=2)
~~~

---

## ⚙️ 1. Pré-requisitos e Preparação (AWS Academy)

1. Ferramentas locais: `Terraform >= 1.11`, `AWS CLI v2`, `kubectl`, `helm`, `python3`.
2. Inicie o laboratório da **AWS Academy**, exporte as credenciais temporárias e defina a senha dos bancos:
~~~bash
export AWS_ACCESS_KEY_ID="SUA_KEY"
export AWS_SECRET_ACCESS_KEY="SUA_SECRET"
export AWS_SESSION_TOKEN="SEU_TOKEN"
export AWS_DEFAULT_REGION="us-east-1"
export TF_VAR_db_password="ToggleMaster2024!"
~~~
3. *(Primeira vez na conta)* Crie o bucket S3 do backend remoto com versionamento e bloqueio público:
~~~bash
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
aws s3api create-bucket --bucket "togglemaster-tfstate-${ACCOUNT_ID}" --region us-east-1
aws s3api put-bucket-versioning --bucket "togglemaster-tfstate-${ACCOUNT_ID}" --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket "togglemaster-tfstate-${ACCOUNT_ID}" \
  --public-access-block-configuration "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
~~~
4. No GitHub (`Settings -> Secrets and variables -> Actions`), mantenha atualizados os 3 Secrets da sessão atual da AWS Academy (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`).

---

## 🏗️ 2. Subindo Toda a Infraestrutura + Cluster (2 Comandos)

~~~bash
# Passo 1: Provisiona toda a infraestrutura na AWS via Terraform
cd terraform
terraform init
terraform apply

# Passo 2: Configura kubectl, Secrets, schemas dos 3 RDS, Metrics Server, Ingress e ArgoCD
cd ..
./scripts/bootstrap-cluster.sh
~~~

Ao final do `bootstrap-cluster.sh`, serão exibidos no terminal:
- **URL do ArgoCD UI** e senha inicial do usuário `admin`;
- **URL Pública da API (Nginx Ingress / Load Balancer)**.

### Populando dados de teste (opcional, para validação rápida):
~~~bash
./scripts/seed-demo-data.sh
~~~

---

## 🔐 3. Fluxo de CI/CD & DevSecOps

A cada **Pull Request** ou **Push na `main`** dentro da pasta de um microsserviço (`services/<servico>/**`):
1. **Build & Unit Test:** Compila Go / valida sintaxe e testes Python;
2. **Lint:** Executa `golangci-lint` (Go) ou `flake8` (Python);
3. **Security Scan (SAST & SCA):** Executa `Trivy` (modo `fs` bloqueando `CRITICAL`) + `gosec` (Go) ou `bandit` (Python, bloqueando severidade `HIGH`);
4. **Docker Build, Scan, Push & GitOps** *(somente na `main`)*: Constrói a imagem, escaneia o container com `Trivy`, publica no **AWS ECR** com a tag `v1.0.0-<commit_hash>` e atualiza automaticamente o `deployment.yaml` correspondente em `gitops/apps/`, permitindo que o **ArgoCD** sincronize no EKS sem intervenção manual.

---

## 💸 4. Economia de Créditos (FinOps)

Para desligar os recursos que cobram por hora (**3 RDS + Redis + EKS**) preservando Rede, ECRs (com imagens), SQS e DynamoDB:
~~~bash
./scripts/destroy-heavy.sh
~~~
*(Para remover absolutamente toda a infraestrutura gerenciada pelo Terraform, execute `terraform -chdir=terraform destroy`.)*
