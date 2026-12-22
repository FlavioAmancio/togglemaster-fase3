variable "project_name" {
  description = "Nome do projeto, usado nos identificadores dos bancos e do Redis."
  type        = string
}

variable "vpc_id" {
  description = "ID da VPC onde o security group dos bancos sera criado."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR da VPC. Unica origem permitida nas portas do PostgreSQL e do Redis."
  type        = string
  default     = "10.0.0.0/16"
}

variable "private_subnet_ids" {
  description = "IDs das subnets privadas usadas pelos subnet groups do RDS e do ElastiCache."
  type        = list(string)
}

variable "db_password" {
  description = "Senha do usuario postgres nos tres bancos RDS. Informe via TF_VAR_db_password ou -var."
  type        = string
  sensitive   = true
}
