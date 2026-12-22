variable "region" {
  description = "Regiao AWS onde os recursos serao criados."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Nome do projeto, usado nas tags Name dos recursos."
  type        = string
  default     = "togglemaster"
}

variable "db_password" {
  description = "Senha do usuario postgres nos bancos RDS. Informe via TF_VAR_db_password ou -var. Nao coloque valor default."
  type        = string
  sensitive   = true
}
